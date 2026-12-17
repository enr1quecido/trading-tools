//+------------------------------------------------------------------+
//| Daily Trading Limits v1.03.mq5                                   |
//| Author: Enrique Briceno                                          |
//| Copyright (c) 2026 Enrique Briceno | License: MIT                  |
//| Native MT5 indicator for FTMO intraday USD/EUR accounts.           |
//| Alerts only; no order placement, modification or closure.        |
//| UNCOMPILED / UNTESTED IN MT5. Validate on a demo account.          |
//+------------------------------------------------------------------+
#property copyright "Copyright (c) 2026 Enrique Briceno"
#property version   "1.03"
#property strict
#property indicator_chart_window
#property indicator_buffers 0
#property indicator_plots 0

input group "Personal daily limits (account currency)"
input double InpDailyProfitTarget = 500.0;  // Daily profit target
input double InpDailyLossLimit    = 250.0;  // Daily loss limit (positive amount)
input int    InpMaxStopLosses     = 4;      // Maximum qualifying losing positions
input double InpStopLossThresholdEUR = 100.0; // Minimum net loss per position (EUR)
input group "Popup settings"
input int    InpResetPopup = 0;            // Increase number to re-arm popup (not P/L)
input bool   InpPlaySound = true;          // Play alert sound once per trigger
input bool   InpNativeAlert = false;       // Also show standard MT5 Alert window

// 0 = not triggered; +1/+2 = visible goal/loss; -1/-2 = acknowledged.
// Loss takes priority if both conditions are met. Never clear a reached limit.
const string PREFIX="DTL100_";
const int GOAL=1, LIMIT=2;
string g_key="",g_account="",g_currency="",g_fx="",g_last_issue="";
bool g_inverse=false,g_active=false,g_history_ok=false,g_count_ok=false;
int g_state=0,g_displayed=0,g_day=0,g_losses=0;
double g_realized=0,g_peak=0,g_low=0,g_last_balance=0;
ulong g_last_scan=0;
int g_last_positions=-1;

struct CashRow { long msc; ulong ticket; double net; };

bool Finite(const double v) { return MathIsValidNumber(v); }
void Issue(const string s)
{
   if(s==g_last_issue) return;
   if(s!="") Print("Daily Trading Limits: ",s);
   else if(g_last_issue!="") Print("Daily Trading Limits: monitoring restored.");
   g_last_issue=s;
}

// FTMO day is Prague/Berlin time. MetaTrader server follows US DST
// (GMT+2 winter / GMT+3 summer). Reject inconsistent clocks.
datetime DateAt(const int year,const int month,const int day,const int hour)
{
   MqlDateTime t; ZeroMemory(t); t.year=year; t.mon=month; t.day=day; t.hour=hour;
   return StructToTime(t);
}
datetime FirstSunday(const int year,const int month,const int hour)
{
   datetime d=DateAt(year,month,1,hour); MqlDateTime t;
   TimeToStruct(d,t); return d+((7-t.day_of_week)%7)*86400;
}
datetime LastSunday(const int year,const int month,const int hour)
{
   datetime d=DateAt(year,month,31,hour); MqlDateTime t;
   TimeToStruct(d,t); return d-t.day_of_week*86400;
}
int PragueOffset(const datetime utc)
{
   MqlDateTime t; TimeToStruct(utc,t);
   return (utc>=LastSunday(t.year,3,1) && utc<LastSunday(t.year,10,1)) ? 7200:3600;
}
int ServerOffset(const datetime utc)
{
   MqlDateTime t; TimeToStruct(utc,t);
   datetime start=FirstSunday(t.year,3,7)+7*86400;
   datetime end=FirstSunday(t.year,11,6);
   return (utc>=start && utc<end) ? 10800:7200;
}
bool TradingDay(datetime &now,datetime &start,int &day)
{
   if(!TerminalInfoInteger(TERMINAL_CONNECTED)) return false;
   datetime utc=TimeGMT(); now=TimeTradeServer();
   if(utc<=0 || now<=0 || MathAbs((double)(now-utc-ServerOffset(utc)))>90.0) return false;
   MqlDateTime local;
   if(!TimeToStruct(utc+PragueOffset(utc),local)) return false;
   day=local.year*10000+local.mon*100+local.day;
   // Determine offset at the actual midnight, not at current time on DST day.
   datetime local_midnight=DateAt(local.year,local.mon,local.day,0);
   datetime utc_midnight=local_midnight-PragueOffset(local_midnight-3600);
   if(utc_midnight+PragueOffset(utc_midnight)!=local_midnight)
      utc_midnight=local_midnight-PragueOffset(local_midnight-7200);
   if(utc_midnight+PragueOffset(utc_midnight)!=local_midnight) return false;
   start=utc_midnight+ServerOffset(utc_midnight);
   return start<=now;
}

// Terminal-local persistence keyed by server, account and Prague date.
uint ServerHash(const string s)
{
   uint h=2166136261;
   for(int i=0;i<StringLen(s);i++) h=(uint)((h^(uint)StringGetCharacter(s,i))*16777619);
   return h;
}
string AccountKey()
{
   long login=AccountInfoInteger(ACCOUNT_LOGIN);
   string server=AccountInfoString(ACCOUNT_SERVER);
   if(login<=0 || server=="") return "";
   return StringFormat("DTL1_%u_%I64d",ServerHash(server),login);
}
bool SaveState(const int state)
{
   if(g_key=="") return false;
   g_state=state; // Keep monitoring in memory even if storage fails.
   if(GlobalVariableSet(g_key,(double)state)==0)
   { Print("Daily Trading Limits: unable to persist alert state: ",GetLastError()); return false; }
   GlobalVariablesFlush(); return true;
}
void ReadState()
{
   double v;
   if(g_key!="" && GlobalVariableGet(g_key,v) && (v==0 || v==1 || v==2 || v==-1 || v==-2))
      g_state=(int)v;
}
void ClearPanel()
{
   ObjectDelete(0,PREFIX+"BG"); ObjectDelete(0,PREFIX+"TITLE");
   ObjectDelete(0,PREFIX+"LINE1"); ObjectDelete(0,PREFIX+"LINE2");
   ObjectDelete(0,PREFIX+"OK");
   g_displayed=0; ChartRedraw(0);
}
void ResetCache()
{
   g_history_ok=false; g_count_ok=false; g_last_scan=0;
   g_realized=0; g_peak=0; g_low=0; g_losses=0; g_last_positions=-1;
}
void SelectDay(const string account,const int day)
{
   ClearPanel(); ResetCache(); g_state=0; g_account=account; g_day=day;
   g_key=account+"_"+IntegerToString(day); ReadState();
   // A new positive token re-opens a previously acknowledged alert only.
   // It cannot wipe history or allow extra risk. Consumed per account/day.
   string reset_key=g_key+"_R"; double last=0;
   if(InpResetPopup>0 && (!GlobalVariableGet(reset_key,last) || last!=(double)InpResetPopup))
   {
      if(GlobalVariableSet(reset_key,(double)InpResetPopup)!=0)
      {
         if(g_state<0) SaveState(-g_state);
         GlobalVariablesFlush();
      }
      else Print("Daily Trading Limits: reset token could not be saved.");
   }
}

bool DealMoney(const ulong ticket,double &net)
{
   double profit,commission,swap,fee;
   if(!HistoryDealGetDouble(ticket,DEAL_PROFIT,profit) ||
      !HistoryDealGetDouble(ticket,DEAL_COMMISSION,commission) ||
      !HistoryDealGetDouble(ticket,DEAL_SWAP,swap) ||
      !HistoryDealGetDouble(ticket,DEAL_FEE,fee)) return false;
   net=profit+commission+swap+fee; return Finite(net);
}
bool MarketDeal(const long type) { return type==DEAL_TYPE_BUY || type==DEAL_TYPE_SELL; }
bool TradingCostDeal(const long type)
{
   return type==DEAL_TYPE_COMMISSION || type==DEAL_TYPE_COMMISSION_DAILY ||
          type==DEAL_TYPE_COMMISSION_MONTHLY || type==DEAL_TYPE_COMMISSION_AGENT_DAILY ||
          type==DEAL_TYPE_COMMISSION_AGENT_MONTHLY || type==DEAL_TYPE_CHARGE;
}
bool PositionOpen(const ulong id)
{
   for(int i=0;i<PositionsTotal();i++)
   {
      ulong ticket=PositionGetTicket(i);
      if(ticket!=0 && (ulong)PositionGetInteger(POSITION_IDENTIFIER)==id) return true;
   }
   return false;
}
bool FindFX()
{
   if(g_fx!="") return true;
   for(int pass=0;pass<2;pass++)
   {
      bool selected=(pass==0);
      int n=SymbolsTotal(selected);
      for(int i=0;i<n;i++)
      {
         string symbol=SymbolName(i,selected);
         string base=SymbolInfoString(symbol,SYMBOL_CURRENCY_BASE);
         string quote=SymbolInfoString(symbol,SYMBOL_CURRENCY_PROFIT);
         bool direct=(base=="EUR" && quote=="USD"), inverse=(base=="USD" && quote=="EUR");
         if(!direct && !inverse) continue;
         long mode;
         if(!SymbolInfoInteger(symbol,SYMBOL_TRADE_CALC_MODE,mode) ||
            (mode!=SYMBOL_CALC_MODE_FOREX && mode!=SYMBOL_CALC_MODE_FOREX_NO_LEVERAGE)) continue;
         if(!SymbolSelect(symbol,true)) continue;
         g_fx=symbol; g_inverse=inverse; return true;
      }
   }
   return false;
}
bool LossEUR(const double amount,const datetime closed,double &eur)
{
   if(g_currency=="EUR") { eur=NormalizeDouble(amount,2); return true; }
   if(g_currency!="USD" || !FindFX()) return false;
   datetime minute=(datetime)(((long)closed/60)*60);
   MqlRates rates[1];
   if(CopyRates(g_fx,PERIOD_M1,minute,1,rates)!=1 || rates[0].time!=minute ||
      !Finite(rates[0].open) || rates[0].open<=0) return false;
   eur=NormalizeDouble(g_inverse ? amount*rates[0].open : amount/rates[0].open,2);
   return Finite(eur);
}
// Group all deals of a fully closed position. Partial exits are not
// counted separately. A netting reversal cannot be reconstructed as one
// simple position and is explicitly flagged, not counted as a normal SL.
bool ClosedPositionLoss(const ulong id,const datetime start,const datetime now,bool &qualifies)
{
   qualifies=false;
   if(PositionOpen(id)) return true;
   if(!HistorySelectByPosition(id)) return false;
   int n=HistoryDealsTotal(); if(n<=0) return false;
   double net=0,entered=0,exited=0; datetime closed=0;
   for(int i=0;i<n;i++)
   {
      ulong ticket=HistoryDealGetTicket(i); long type,entry,when; double cash,volume;
      if(ticket==0 || !HistoryDealGetInteger(ticket,DEAL_TYPE,type) || !DealMoney(ticket,cash)) return false;
      if(!MarketDeal(type)) { if(TradingCostDeal(type)) net+=cash; continue; }
      if(!HistoryDealGetInteger(ticket,DEAL_ENTRY,entry) || !HistoryDealGetInteger(ticket,DEAL_TIME,when) ||
         !HistoryDealGetDouble(ticket,DEAL_VOLUME,volume) || !Finite(volume) || volume<=0) return false;
      if(entry==DEAL_ENTRY_IN) entered+=volume;
      else if(entry==DEAL_ENTRY_OUT || entry==DEAL_ENTRY_OUT_BY)
      { exited+=volume; if(when>(long)closed) closed=(datetime)when; }
      else return false;
      net+=cash;
   }
   if(entered<=0 || MathAbs(entered-exited)>1e-7 || closed<start || closed>now+5) return false;
   net=NormalizeDouble(net,2);
   if(net>=0) return true;
   double eur;
   if(!LossEUR(-net,closed,eur)) return false;
   qualifies=(eur>=InpStopLossThresholdEUR); return true;
}

// Read all trading cashflows since Prague midnight, across all symbols.
// Deposits/withdrawals and non-trading adjustments do not count as P/L.
// Sort by actual execution time to reconstruct first-hits after a restart.
bool ScanHistory(const datetime start,const datetime now)
{
   g_history_ok=false; g_count_ok=false;
   if(!HistorySelect(start,now+5)) return false;
   CashRow rows[]; ulong ids[];
   const int n=HistoryDealsTotal();
   for(int i=0;i<n;i++)
   {
      ulong t=HistoryDealGetTicket(i); long type,msc,entry,id; double net;
      if(t==0 || !HistoryDealGetInteger(t,DEAL_TYPE,type)) return false;
      if(!MarketDeal(type) && !TradingCostDeal(type)) continue;
      if(!HistoryDealGetInteger(t,DEAL_TIME_MSC,msc) || !DealMoney(t,net)) return false;
      if(msc<(long)start*1000 || msc>(long)(now+5)*1000) continue;
      int k=ArraySize(rows); if(ArrayResize(rows,k+1)!=k+1) return false;
      rows[k].msc=msc; rows[k].ticket=t; rows[k].net=net;
      if(!MarketDeal(type)) continue;
      if(!HistoryDealGetInteger(t,DEAL_ENTRY,entry)) return false;
      if(entry!=DEAL_ENTRY_OUT && entry!=DEAL_ENTRY_OUT_BY && entry!=DEAL_ENTRY_INOUT) continue;
      if(!HistoryDealGetInteger(t,DEAL_POSITION_ID,id) || id<=0) return false;
      bool seen=false;
      for(int j=0;j<ArraySize(ids);j++) if(ids[j]==(ulong)id) { seen=true; break; }
      if(!seen) { k=ArraySize(ids); if(ArrayResize(ids,k+1)!=k+1) return false; ids[k]=(ulong)id; }
   }
   for(int i=1;i<ArraySize(rows);i++)
   {
      CashRow key=rows[i]; int j=i-1;
      while(j>=0 && (rows[j].msc>key.msc || (rows[j].msc==key.msc && rows[j].ticket>key.ticket)))
      { rows[j+1]=rows[j]; j--; }
      rows[j+1]=key;
   }
   double p=0,peak=0,low=0;
   for(int i=0;i<ArraySize(rows);i++)
   {
      p+=rows[i].net; peak=MathMax(peak,NormalizeDouble(p,2)); low=MathMin(low,NormalizeDouble(p,2));
   }
   if(!Finite(p)) return false;
   g_realized=NormalizeDouble(p,2); g_peak=peak; g_low=low; g_history_ok=true;
   // HistorySelectByPosition replaces the selection, so use the captured IDs.
   int losses=0; bool complete=true;
   for(int i=0;i<ArraySize(ids);i++)
   {
      bool qualifies=false;
      if(!ClosedPositionLoss(ids[i],start,now,qualifies)) { complete=false; continue; }
      if(qualifies) losses++;
   }
   g_losses=losses; g_count_ok=complete;
   return true;
}

// Chart popup, no DLL or blocking MessageBox. All text is black and bold.
bool CreateObject(const string name,const ENUM_OBJECT type)
{
   if(ObjectFind(0,name)<0 && !ObjectCreate(0,name,type,0,0,0)) return false;
   ObjectSetInteger(0,name,OBJPROP_CORNER,CORNER_LEFT_UPPER);
   ObjectSetInteger(0,name,OBJPROP_BACK,false);
   ObjectSetInteger(0,name,OBJPROP_HIDDEN,true);
   ObjectSetInteger(0,name,OBJPROP_SELECTABLE,false);
   ObjectSetInteger(0,name,OBJPROP_SELECTED,false);
   return true;
}
bool TextLabel(const string name,const string value,const int x,const int y,const int font)
{
   if(!CreateObject(name,OBJ_LABEL)) return false;
   ObjectSetInteger(0,name,OBJPROP_ANCHOR,ANCHOR_CENTER);
   ObjectSetInteger(0,name,OBJPROP_XDISTANCE,x);
   ObjectSetInteger(0,name,OBJPROP_YDISTANCE,y);
   ObjectSetInteger(0,name,OBJPROP_COLOR,clrBlack);
   ObjectSetInteger(0,name,OBJPROP_FONTSIZE,font);
   ObjectSetInteger(0,name,OBJPROP_ZORDER,20);
   ObjectSetString(0,name,OBJPROP_FONT,"Arial Bold");
   return ObjectSetString(0,name,OBJPROP_TEXT,value);
}
bool DrawPanel(const int kind)
{
   int cw=(int)ChartGetInteger(0,CHART_WIDTH_IN_PIXELS,0);
   int ch=(int)ChartGetInteger(0,CHART_HEIGHT_IN_PIXELS,0);
   if(cw<100 || ch<100) return false;
   int w=(int)MathMin(650,cw-16), h=(int)MathMin(260,ch-12);
   int x=(cw-w)/2,y=(ch-h)/2;
   int title_font=(int)MathMax(8,MathMin(28,MathMin(w/16,h/7)));
   int body_font=(int)MathMax(6,MathMin(18,MathMin(w/36,h/11)));
   const color panel_color=(kind==GOAL ? clrDeepSkyBlue : clrRed);
   string bg=PREFIX+"BG",ok=PREFIX+"OK";
   if(!CreateObject(bg,OBJ_RECTANGLE_LABEL)) return false;
   ObjectSetInteger(0,bg,OBJPROP_XDISTANCE,x); ObjectSetInteger(0,bg,OBJPROP_YDISTANCE,y);
   ObjectSetInteger(0,bg,OBJPROP_XSIZE,w); ObjectSetInteger(0,bg,OBJPROP_YSIZE,h);
   ObjectSetInteger(0,bg,OBJPROP_BGCOLOR,panel_color); ObjectSetInteger(0,bg,OBJPROP_COLOR,clrBlack);
   ObjectSetInteger(0,bg,OBJPROP_BORDER_TYPE,BORDER_FLAT); ObjectSetInteger(0,bg,OBJPROP_WIDTH,2);
   ObjectSetInteger(0,bg,OBJPROP_ZORDER,10);
   if(!TextLabel(PREFIX+"TITLE","STOP TRADING",x+w/2,y+h/5,title_font)) return false;
   if(!TextLabel(PREFIX+"LINE1",kind==GOAL?"CONGRATS!":"BETTER LUCK TOMORROW.",x+w/2,y+h*45/100,body_font)) return false;
   if(!TextLabel(PREFIX+"LINE2",kind==GOAL?"YOU REACHED YOUR GOAL":"YOU REACHED YOUR LIMIT",x+w/2,y+h*58/100,body_font)) return false;
   if(!CreateObject(ok,OBJ_BUTTON)) return false;
   int bw=(int)MathMin(140,w-20),bh=(int)MathMin(32,h/5);
   ObjectSetInteger(0,ok,OBJPROP_XDISTANCE,x+(w-bw)/2);
   ObjectSetInteger(0,ok,OBJPROP_YDISTANCE,y+h-bh-8);
   ObjectSetInteger(0,ok,OBJPROP_XSIZE,bw); ObjectSetInteger(0,ok,OBJPROP_YSIZE,bh);
   ObjectSetInteger(0,ok,OBJPROP_BGCOLOR,panel_color); ObjectSetInteger(0,ok,OBJPROP_COLOR,clrBlack);
   ObjectSetInteger(0,ok,OBJPROP_BORDER_COLOR,clrBlack); ObjectSetInteger(0,ok,OBJPROP_FONTSIZE,(int)MathMin(11,body_font));
   ObjectSetInteger(0,ok,OBJPROP_ZORDER,30); ObjectSetInteger(0,ok,OBJPROP_STATE,false);
   ObjectSetString(0,ok,OBJPROP_FONT,"Arial Bold"); ObjectSetString(0,ok,OBJPROP_TEXT,"OK");
   g_displayed=kind; ChartRedraw(0); return true;
}
void Present(const int kind,const bool notify)
{
   if(kind<=0) { if(g_displayed!=0) ClearPanel(); return; }
   if(g_displayed!=kind)
   {
      ClearPanel();
      if(!DrawPanel(kind)) { ClearPanel(); Print("Daily Trading Limits: popup drawing failed; retrying."); }
      else ChartSetInteger(0,CHART_BRING_TO_TOP,true);
   }
   if(notify)
   {
      string msg=kind==GOAL?"STOP TRADING - CONGRATS! YOU REACHED YOUR GOAL":"STOP TRADING - BETTER LUCK TOMORROW. YOU REACHED YOUR LIMIT";
      Print("Daily Trading Limits: ",msg);
      if(InpPlaySound && !PlaySound("alert.wav")) Print("Daily Trading Limits: alert.wav unavailable.");
      if(InpNativeAlert) Alert(msg);
   }
}

void Monitor()
{
   string account=AccountKey();
   if(account!=g_account)
   {
      ClearPanel(); ResetCache(); g_key=""; g_day=0; g_state=0; g_fx=""; g_inverse=false;
      g_account=account; g_currency=AccountInfoString(ACCOUNT_CURRENCY);
   }
   string server=AccountInfoString(ACCOUNT_SERVER); StringToUpper(server);
   if(account=="" || StringFind(server,"FTMO")<0 || (g_currency!="USD" && g_currency!="EUR"))
   { Issue("FTMO USD/EUR account required."); return; }
   datetime now,start; int day;
   if(!TradingDay(now,start,day)) { Issue("Connection or FTMO clock unavailable; limits cannot be verified."); return; }
   if(day!=g_day || g_key=="") SelectDay(account,day);
   ReadState();
   double balance=AccountInfoDouble(ACCOUNT_BALANCE),equity=AccountInfoDouble(ACCOUNT_EQUITY);
   if(!Finite(balance) || !Finite(equity) || balance<=0) { Issue("Account balance/equity unavailable."); Present(g_state,false); return; }
   int positions=PositionsTotal(); ulong tick=GetTickCount64();
   bool changed=balance!=g_last_balance || positions!=g_last_positions;
   if(!g_history_ok || changed || tick-g_last_scan>=5000 || (!g_count_ok && tick-g_last_scan>=2000))
   {
      g_last_scan=tick; g_last_balance=balance; g_last_positions=positions;
      if(!ScanHistory(start,now)) { Issue("Daily history unavailable; limits cannot be verified."); Present(g_state,false); return; }
      if(account!=AccountKey() || MathAbs(AccountInfoDouble(ACCOUNT_BALANCE)-balance)>0.001 || PositionsTotal()!=positions)
      { ResetCache(); return; }
   }
   Issue(g_count_ok?"":"Loss-count history/FX incomplete (e.g. reversal or missing FX minute); monetary limits still monitored.");
   equity=AccountInfoDouble(ACCOUNT_EQUITY);
   if(!Finite(equity) || account!=AccountKey() || MathAbs(AccountInfoDouble(ACCOUNT_BALANCE)-balance)>0.001)
   { ResetCache(); return; }
   // FTMO daily equity-based P/L: trading cashflows since midnight plus
   // current floating P/L. Exclude credit (not trading profit).
   double daily_equity=g_realized+equity-balance-AccountInfoDouble(ACCOUNT_CREDIT);
   int wanted=0;
   if(g_low<=-InpDailyLossLimit || daily_equity<=-InpDailyLossLimit || g_losses>=InpMaxStopLosses) wanted=LIMIT;
   else if(g_peak>=InpDailyProfitTarget) wanted=GOAL;
   bool notify=false;
   int old=(int)MathAbs(g_state);
   if(wanted>old)
   {
      SaveState(wanted); notify=true;
      PrintFormat("Daily Trading Limits: account %I64d %s | day %d | realized %.2f | peak %.2f | equity P/L %.2f | losses %d",
                  AccountInfoInteger(ACCOUNT_LOGIN),g_currency,g_day,g_realized,g_peak,daily_equity,g_losses);
   }
   Present(g_state,notify);
}

int OnInit()
{
   if(!Finite(InpDailyProfitTarget) || InpDailyProfitTarget<=0 ||
      !Finite(InpDailyLossLimit) || InpDailyLossLimit<=0 || InpMaxStopLosses<1 ||
      !Finite(InpStopLossThresholdEUR) || InpStopLossThresholdEUR<0 || InpResetPopup<0)
      return INIT_PARAMETERS_INCORRECT;
   if(MQLInfoInteger(MQL_TESTER)) { Print("Daily Trading Limits: use a connected FTMO demo terminal."); return INIT_FAILED; }
   ClearPanel();
   if(!EventSetTimer(1)) return INIT_FAILED;
   // Clean-chart convention: hide native MT5 trade overlays on this chart.
   // This does not delete indicator objects or modify actual trade orders.
   if(!ChartSetInteger(0,CHART_SHOW_TRADE_HISTORY,false))
      Print("Daily Trading Limits: could not hide trade history.");
   if(!ChartSetInteger(0,CHART_SHOW_TRADE_LEVELS,false))
      Print("Daily Trading Limits: could not hide trade levels.");
   ChartRedraw(0);
   g_active=true; Monitor(); return INIT_SUCCEEDED;
}
int OnCalculate(const int rates_total,const int prev_calculated,const int begin,const double &price[])
{
   return rates_total;
}
void OnTimer() { if(g_active) Monitor(); }
void OnChartEvent(const int id,const long &lparam,const double &dparam,const string &sparam)
{
   if(!g_active) return;
   if(id==CHARTEVENT_OBJECT_CLICK && sparam==PREFIX+"OK" && g_state>0)
   {
      if(AccountKey()!=g_account) { Monitor(); return; }
      SaveState(-g_state); ClearPanel();
   }
   else if(id==CHARTEVENT_CHART_CHANGE && g_state>0)
   {
      if(!DrawPanel(g_state)) ClearPanel();
   }
}
void OnDeinit(const int reason)
{
   EventKillTimer(); g_active=false; ClearPanel();
}
//+------------------------------------------------------------------+
