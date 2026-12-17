//+--------------------------------------------------------------------------+
//| FTMO Risk & Volume.mq5                                                   |
//| Author: Enrique Briceno                                                  |
//| Copyright (c) 2026 Enrique Briceno | License: MIT                        |
//| v1.15: experimental conservative dynamic risk for FTMO 2-Step.           |
//| Native indicator; no orders, external libraries or automated protection. |
//| UNCOMPILED / UNTESTED IN MT5: validate on demo before relying on.        |
//+--------------------------------------------------------------------------+
#property copyright "Copyright (c) 2026 Enrique Briceno"
#property link "https://github.com/enr1quecido/trading-tools"
#property version "1.15"
#property indicator_chart_window
#property indicator_buffers 1
#property indicator_plots 1
#property indicator_type1 DRAW_NONE
#property indicator_label1 ""
#property strict
#property description "FTMO 2-Step conservative DAX sizing (M1/M5). Experimental; no trade execution."

enum FTMOPhase { Challenge=0, Verification=1, Funded=2 };
input ENUM_BASE_CORNER InpLabelPosition=CORNER_LEFT_LOWER; // Label position
input group "Account risk profile (save once per account)"
input long InpSettingsAccountLogin=0;            // Save settings for account login (0 = load saved)
input double InpInitialAccountSize=100000.0;      // Initial account size (account currency)
input double InpSafetyReservePercent=0.50;        // Safety reserve (% of initial size)
input FTMOPhase InpPhase=Challenge;               // FTMO phase
input int InpMaxDailyStopLosses=4;                // Maximum qualifying losses / budget divisor
input double InpStopLossThresholdEUR=100.0;       // Minimum qualifying loss (EUR)
input group "Trading cost allowance (account currency)"
input double InpRoundTripCostsPerLot=0.0;          // Commission + fees per lot
input double InpExtraSlippagePoints=0.0;          // Extra adverse execution distance (DAX pts)

const string RISK_SYMBOL="GER40.cash", PREFIX="FTMO_RV_IND_";
const double M1_SL=20.0, M5_SL=40.0, MONEY_TOL=0.011;
// Personal experimental limits, scaled to initial account capital/currency.
// On 100K: 125 per entry, 250 daily loss, 500 daily realized profit.
const double PERSONAL_ENTRY_FRACTION=0.00125, PERSONAL_LOSS_FRACTION=0.0025, PERSONAL_PROFIT_FRACTION=0.005;
const int PROFILE_MAGIC=26012108, LEGACY_MAGIC=26012101, PLAN_MAGIC=26012111;
// Keep the exact v1.10 profile layout; existing account files remain readable.
struct AccountProfile
{
   int magic;
   long login;
   int currency_code;
   double initial;
   double reserve_pct;
   int phase;
   int planned; // legacy field; no longer used for sizing
   int max_losses;
   double threshold_eur;
   double fees_per_lot;
   double slippage;
};
struct LegacyState
{
   int magic;
   int day;
   int phase;
   int planned;
   double start_balance;
   double budget;
   double gross_losses;
   int trades;
   int losers;
};
struct DailyPlan
{
   int magic,day,phase,divisor;
   double start_balance,budget,threshold,initial,reserve,fees,slippage;
   double point_value,estimated_cost,lot_m1,lot_m5,volume_step;
   long locked_at;
   int trades,losers,breached;
   double gross_losses;
};
struct DealRow
{
   ulong ticket,position_id,order;
   long time_msc,entry;
   double volume,net;
};
struct DayTrade
{
   ulong position_id,entry_order;
   long close_msc;
   double entered,exited,net,day_pnl_at_close;
};
struct DayInfo
{
   double start_balance,realized_pnl,gross_losses,lowest_realized_pnl,highest_realized_pnl,observed_cost_per_lot;
   int trades,losers;
};
struct RiskMarket
{
   double bid,ask,tick_size,point,min_volume,max_volume,step;
   double margin_free,cost_per_lot,stop_distance,loss_per_price_unit,margin_per_lot;
   int volume_digits;
};
AccountProfile g_profile;
double g_initial=0,g_equity_floor=0,g_daily_limit=0,g_reserve=0;
string g_currency="",g_profile_identity="",g_eur_usd_symbol="";
string g_last_status="",g_last_loss_report="",g_profile_report="";
bool g_profile_saved=false,g_eur_usd_inverse=false,g_active=false,g_dirty=false;
double g_hidden[];

bool ValidNumber(const double n) { return MathIsValidNumber(n); }

// Original sheet risk model; unchanged from v1.10.
double ModelBudget(const double balance,const FTMOPhase phase)
{
   double total_room=MathMax(0.0,balance-g_equity_floor);
   double usable=MathMax(0.0,total_room-g_reserve);
   double cap=MathMin(g_daily_limit-g_reserve,usable);
   if(phase==Funded)
      return MathFloor(MathMax(0.0,MathMin(cap,MathMin(0.10*total_room,0.01*g_initial))));
   double target=NormalizeDouble(g_initial*(phase==Challenge ? 1.10 : 1.05),2);
   if(balance>=target) return 0.0;
   cap=MathMin(cap,g_initial*(phase==Challenge ? 0.02 : 0.015));
   cap=MathMin(cap,(0.02*g_initial/(0.10*g_initial-g_reserve))*usable);
   cap=MathMin(cap,MathMax(0.0015*g_initial,1.5*(target-balance)));
   return MathFloor(MathMax(0.0,cap));
}
double PersonalLossLimit() { return NormalizeDouble(g_initial*PERSONAL_LOSS_FRACTION,2); }
double PersonalProfitTarget() { return NormalizeDouble(g_initial*PERSONAL_PROFIT_FRACTION,2); }
double InitialEntryRisk(const DailyPlan &p)
{
   return MathMax(0.0,MathMin(MathFloor(p.budget/p.divisor),NormalizeDouble(g_initial*PERSONAL_ENTRY_FRACTION,2)));
}
double SafetyFloor(const DailyPlan &p)
{
   return MathMax(p.start_balance-MathMin(p.budget,PersonalLossLimit()),
          MathMax(g_equity_floor+g_reserve,p.start_balance-g_daily_limit+g_reserve));
}
bool TargetReached(const double balance)
{
   if(g_profile.phase==Funded) return false;
   double target=NormalizeDouble(g_initial*(g_profile.phase==Challenge ? 1.10 : 1.05),2);
   return balance>=target;
}

// Prague/Berlin midnight; preserve the existing FTMO server-clock checks.
datetime DateAt(const int year,const int month,const int day,const int hour)
{
   MqlDateTime d; ZeroMemory(d); d.year=year; d.mon=month; d.day=day; d.hour=hour;
   return StructToTime(d);
}
datetime FirstSunday(const int year,const int month,const int hour)
{
   datetime d=DateAt(year,month,1,hour); MqlDateTime s; TimeToStruct(d,s);
   return d+(datetime)((7-s.day_of_week)%7)*86400;
}
datetime LastSunday(const int year,const int month,const int hour)
{
   datetime d=DateAt(year,month,31,hour); MqlDateTime s; TimeToStruct(d,s);
   return d-(datetime)s.day_of_week*86400;
}
int PragueOffset(const datetime utc)
{
   MqlDateTime d; TimeToStruct(utc,d);
   return (utc>=LastSunday(d.year,3,1) && utc<LastSunday(d.year,10,1)) ? 7200 : 3600;
}
int ServerOffset(const datetime utc)
{
   MqlDateTime d; TimeToStruct(utc,d);
   datetime start=FirstSunday(d.year,3,7)+7*86400,end=FirstSunday(d.year,11,6);
   return (utc>=start && utc<end) ? 10800 : 7200;
}
bool GetTradingDay(datetime &server_now,datetime &server_start,int &day,string &why)
{
   if(MQLInfoInteger(MQL_TESTER)) { why="Live/demo terminal required"; return false; }
   if(!TerminalInfoInteger(TERMINAL_CONNECTED)) { why="Disconnected"; return false; }
   datetime utc=TimeGMT(); server_now=TimeTradeServer();
   if(utc<=0 || server_now<=0 || TimeCurrent()<=0) { why="Clock unavailable"; return false; }
   if(MathAbs((double)(server_now-utc-ServerOffset(utc)))>90.0 ||
      MathAbs((double)(server_now-TimeCurrent()))>60.0)
      { why="Check FTMO server / Windows clock"; return false; }
   MqlDateTime local;
   if(!TimeToStruct(utc+PragueOffset(utc),local)) { why="Clock conversion failed"; return false; }
   if(local.day_of_week==0 || local.day_of_week==6) { why="Weekend"; return false; }
   day=local.year*10000+local.mon*100+local.day;
   datetime utc_midnight=DateAt(local.year,local.mon,local.day,0)-PragueOffset(utc);
   server_start=utc_midnight+ServerOffset(utc_midnight);
   if(server_start>server_now) { why="Invalid daily reset"; return false; }
   return true;
}

// Account profile: same key and binary layout as v1.10. Old daily state
// remains untouched. Fixed-volume plans have a separate versioned file.
string AccountKey()
{
   string server=AccountInfoString(ACCOUNT_SERVER); uint hash=2166136261;
   for(int i=0;i<StringLen(server);i++) hash=(uint)((hash^(uint)StringGetCharacter(server,i))*16777619);
   return "FTMO_RV_"+IntegerToString(AccountInfoInteger(ACCOUNT_LOGIN))+"_"+StringFormat("%08X",hash);
}
string ProfileFile() { return AccountKey()+"_profile.bin"; }
string LegacyFile(const int day) { return AccountKey()+"_"+IntegerToString(day)+".bin"; }
string PlanFile(const int day) { return AccountKey()+"_"+IntegerToString(day)+"_fixed_v111.bin"; }
int CurrencyCode() { return g_currency=="USD" ? 1 : (g_currency=="EUR" ? 2 : 0); }
bool ValidProfile(const AccountProfile &p)
{
   return p.magic==PROFILE_MAGIC && p.login==AccountInfoInteger(ACCOUNT_LOGIN) &&
      p.currency_code==CurrencyCode() && p.currency_code>0 &&
      ValidNumber(p.initial) && p.initial>=100 && ValidNumber(p.reserve_pct) &&
      p.reserve_pct>=0 && p.reserve_pct<5 && p.phase>=0 && p.phase<=2 &&
      p.planned>=1 && p.max_losses>=1 && ValidNumber(p.threshold_eur) && p.threshold_eur>=0 &&
      ValidNumber(p.fees_per_lot) && p.fees_per_lot>=0 && ValidNumber(p.slippage) && p.slippage>=0;
}
void InputProfile(AccountProfile &p)
{
   ZeroMemory(p); p.magic=PROFILE_MAGIC; p.login=AccountInfoInteger(ACCOUNT_LOGIN);
   p.currency_code=CurrencyCode(); p.initial=InpInitialAccountSize;
   p.reserve_pct=InpSafetyReservePercent; p.phase=(int)InpPhase;
   p.planned=InpMaxDailyStopLosses; p.max_losses=InpMaxDailyStopLosses;
   p.threshold_eur=InpStopLossThresholdEUR; p.fees_per_lot=InpRoundTripCostsPerLot;
   p.slippage=InpExtraSlippagePoints;
}
bool SameProfile(const AccountProfile &a,const AccountProfile &b)
{
   // Legacy planned entry count is intentionally ignored.
   return a.initial==b.initial && a.reserve_pct==b.reserve_pct && a.phase==b.phase &&
      a.max_losses==b.max_losses && a.threshold_eur==b.threshold_eur &&
      a.fees_per_lot==b.fees_per_lot && a.slippage==b.slippage;
}
bool ReadProfile(AccountProfile &p,string &why)
{
   int h=FileOpen(ProfileFile(),FILE_READ|FILE_BIN|FILE_COMMON);
   if(h==INVALID_HANDLE) { why="Account settings unavailable"; return false; }
   bool ok=(FileSize(h)==sizeof(p) && FileReadStruct(h,p)==sizeof(p) && ValidProfile(p));
   FileClose(h); if(!ok) why="Account profile invalid"; return ok;
}
bool ResolveProfile(const int day,bool &save_needed,string &why)
{
   string identity=AccountKey();
   if(identity!=g_profile_identity)
   {
      g_profile_identity=identity; g_profile_saved=false; g_eur_usd_symbol="";
      g_eur_usd_inverse=false; g_last_loss_report=""; g_profile_report="";
   }
   save_needed=false; bool exists=FileIsExist(ProfileFile(),FILE_COMMON);
   AccountProfile saved;
   if(exists && !ReadProfile(saved,why)) return false;
   bool apply=(InpSettingsAccountLogin==AccountInfoInteger(ACCOUNT_LOGIN) && !g_profile_saved);
   if(apply)
   {
      InputProfile(g_profile);
      if(!ValidProfile(g_profile)) { why="Invalid account risk inputs"; return false; }
      if(exists && !SameProfile(saved,g_profile) &&
         (FileIsExist(PlanFile(day),FILE_COMMON) || FileIsExist(LegacyFile(day),FILE_COMMON)))
         { why="Profile locked today; load saved settings"; return false; }
      save_needed=(!exists || !SameProfile(saved,g_profile));
      if(!save_needed) g_profile_saved=true;
      else if(exists && !SameProfile(saved,g_profile)) g_profile.planned=saved.planned; // retain legacy value
   }
   else if(exists) g_profile=saved;
   else { why="Set save login to "+IntegerToString(AccountInfoInteger(ACCOUNT_LOGIN)); return false; }
   g_initial=g_profile.initial; g_equity_floor=NormalizeDouble(.90*g_initial,2);
   g_daily_limit=NormalizeDouble(.05*g_initial,2); g_reserve=NormalizeDouble(g_initial*g_profile.reserve_pct/100.0,2);
   if(g_reserve>=g_daily_limit) { why="Reserve exceeds daily limit"; return false; }
   return true;
}
bool SaveProfile(string &why)
{
   if(AccountKey()!=g_profile_identity || !ValidProfile(g_profile)) { why="Account changed"; return false; }
   int h=FileOpen(ProfileFile(),FILE_READ|FILE_WRITE|FILE_BIN|FILE_COMMON);
   if(h==INVALID_HANDLE) { why="Account profile write unavailable"; return false; }
   bool ok=FileSeek(h,0,SEEK_SET) && FileWriteStruct(h,g_profile)==sizeof(g_profile);
   FileFlush(h); ok=ok && FileSize(h)==sizeof(g_profile); FileClose(h);
   if(!ok) { why="Account profile write failed"; return false; }
   g_profile_saved=true; return true;
}

bool ReadDealMoney(const ulong ticket,double &net,double &cost)
{
   double p,c,s,f;
   if(!HistoryDealGetDouble(ticket,DEAL_PROFIT,p) || !HistoryDealGetDouble(ticket,DEAL_COMMISSION,c) ||
      !HistoryDealGetDouble(ticket,DEAL_SWAP,s) || !HistoryDealGetDouble(ticket,DEAL_FEE,f)) return false;
   net=p+c+s+f; cost=MathMax(0.0,-c)+MathMax(0.0,-f);
   return ValidNumber(net) && ValidNumber(cost);
}
// Historical EUR conversion only for losing positions whose final close
// leaves the realized day P/L negative. Missing FX data fails closed.
bool HistoricalLossEUR(const double account_loss,const datetime closed_at,double &eur_loss)
{
   if(g_currency=="EUR") { eur_loss=NormalizeDouble(account_loss,2); return ValidNumber(eur_loss) && eur_loss>=0; }
   if(g_currency!="USD") return false;
   if(g_eur_usd_symbol=="")
   {
      for(int pass=0;pass<2 && g_eur_usd_symbol=="";pass++)
      {
         bool selected=(pass==0); int count=SymbolsTotal(selected);
         for(int i=0;i<count;i++)
         {
            string sym=SymbolName(i,selected);
            string base=SymbolInfoString(sym,SYMBOL_CURRENCY_BASE),quote=SymbolInfoString(sym,SYMBOL_CURRENCY_PROFIT);
            bool direct=(base=="EUR" && quote=="USD"),inverse=(base=="USD" && quote=="EUR");
            if(!direct && !inverse) continue;
            long mode;
            if(!SymbolInfoInteger(sym,SYMBOL_TRADE_CALC_MODE,mode) ||
               (mode!=SYMBOL_CALC_MODE_FOREX && mode!=SYMBOL_CALC_MODE_FOREX_NO_LEVERAGE)) continue;
            if(!SymbolSelect(sym,true)) continue;
            g_eur_usd_symbol=sym; g_eur_usd_inverse=inverse; break;
         }
      }
   }
   if(g_eur_usd_symbol=="" || closed_at<=0) return false;
   datetime minute=(datetime)(((long)closed_at/60)*60); MqlRates rates[1];
   if(CopyRates(g_eur_usd_symbol,PERIOD_M1,minute,1,rates)!=1 || rates[0].time!=minute ||
      !ValidNumber(rates[0].open) || rates[0].open<=0) return false;
   eur_loss=NormalizeDouble(g_eur_usd_inverse ? account_loss*rates[0].open : account_loss/rates[0].open,2);
   return ValidNumber(eur_loss) && eur_loss>=0;
}
// Full account reconciliation, then process today's deals in actual execution
// order. Partial exits are grouped by position; a loss counts only on final
// closure. Day P/L at that instant includes cash from earlier partial exits
// and entry charges. No overnight positions, scale-ins or reversals supported.
bool ReadDayHistory(const datetime from,const datetime now,const double balance,
                    DayInfo &info,string &why,string &loss_report)
{
   ZeroMemory(info); loss_report="";
   if(!HistorySelect(0,now+60)) { why="History unavailable"; return false; }
   int n=HistoryDealsTotal(); if(n<1) { why="Funding history missing"; return false; }
   DealRow rows[]; double all_cash=0.0,today_cash=0.0; bool funding_found=false;
   for(int i=0;i<n;i++)
   {
      ulong t=HistoryDealGetTicket(i); long type,when; double net,cost;
      if(t==0 || !HistoryDealGetInteger(t,DEAL_TYPE,type) || !HistoryDealGetInteger(t,DEAL_TIME,when) ||
         !ReadDealMoney(t,net,cost) || when<=0 || when>now+5)
         { why="Incomplete deal history"; return false; }
      if(i==0)
      {
         if(type!=DEAL_TYPE_BALANCE || MathAbs(net-g_initial)>MONEY_TOL)
            { why="Initial funding / profile mismatch"; return false; }
         funding_found=true; all_cash+=net; continue;
      }
      if(type==DEAL_TYPE_CREDIT) { why="Credit operations unsupported"; return false; }
      all_cash+=net; bool market=(type==DEAL_TYPE_BUY || type==DEAL_TYPE_SELL);
      if(market)
      {
         double vol;
         if(!HistoryDealGetDouble(t,DEAL_VOLUME,vol) || !ValidNumber(vol) || vol<=0)
            { why="Invalid historical volume"; return false; }
         if(HistoryDealGetString(t,DEAL_SYMBOL)==RISK_SYMBOL)
            info.observed_cost_per_lot=MathMax(info.observed_cost_per_lot,2.0*cost/vol);
      }
      if(when<from) continue;
      if(!market) { why="Cash adjustment / separate fee today"; return false; }
      today_cash+=net; long id,entry,order,msc; double vol;
      if(!HistoryDealGetInteger(t,DEAL_POSITION_ID,id) || id<=0 ||
         !HistoryDealGetInteger(t,DEAL_ENTRY,entry) || !HistoryDealGetInteger(t,DEAL_ORDER,order) || order<=0 ||
         !HistoryDealGetInteger(t,DEAL_TIME_MSC,msc) || msc<=0 ||
         !HistoryDealGetDouble(t,DEAL_VOLUME,vol) || !ValidNumber(vol) || vol<=0)
         { why="Position history incomplete"; return false; }
      int j=ArraySize(rows); if(ArrayResize(rows,j+1)!=j+1) { why="History memory error"; return false; }
      rows[j].ticket=t; rows[j].position_id=(ulong)id; rows[j].order=(ulong)order;
      rows[j].time_msc=msc; rows[j].entry=entry; rows[j].volume=vol; rows[j].net=net;
   }
   if(!funding_found || !ValidNumber(all_cash) || MathAbs(all_cash-balance)>MONEY_TOL)
      { why="History / balance mismatch"; return false; }
   info.start_balance=NormalizeDouble(balance-today_cash,2);
   if(!ValidNumber(info.start_balance) || info.start_balance<=0) { why="Midnight balance unavailable"; return false; }
   // Sort by millisecond execution time, then deal ticket for ties.
   for(int i=1;i<ArraySize(rows);i++)
   {
      DealRow key=rows[i]; int j=i-1;
      while(j>=0)
      {
         if(rows[j].time_msc<key.time_msc || (rows[j].time_msc==key.time_msc && rows[j].ticket<=key.ticket)) break;
         rows[j+1]=rows[j]; j--;
      }
      rows[j+1]=key;
   }
   DayTrade trades[]; double running=0;
   for(int i=0;i<ArraySize(rows);i++)
   {
      DealRow d=rows[i]; running+=d.net;
      info.lowest_realized_pnl=MathMin(info.lowest_realized_pnl,NormalizeDouble(running,2));
      info.highest_realized_pnl=MathMax(info.highest_realized_pnl,NormalizeDouble(running,2));
      int j=-1;
      for(int k=0;k<ArraySize(trades);k++) if(trades[k].position_id==d.position_id) { j=k; break; }
      if(j<0)
      {
         if(d.entry!=DEAL_ENTRY_IN) { why="Overnight or missing entry"; return false; }
         j=ArraySize(trades); if(ArrayResize(trades,j+1)!=j+1) { why="History memory error"; return false; }
         ZeroMemory(trades[j]); trades[j].position_id=d.position_id; trades[j].entry_order=d.order;
      }
      if(d.entry==DEAL_ENTRY_IN)
      {
         if(trades[j].entry_order!=d.order || trades[j].exited>0) { why="Multiple entries / scale-in"; return false; }
         trades[j].entered+=d.volume;
      }
      else if(d.entry==DEAL_ENTRY_OUT || d.entry==DEAL_ENTRY_OUT_BY)
      {
         if(trades[j].close_msc>0) { why="Extra exit after closure"; return false; }
         trades[j].exited+=d.volume;
         if(trades[j].exited>trades[j].entered+1e-7) { why="Exit volume mismatch"; return false; }
         if(MathAbs(trades[j].entered-trades[j].exited)<=1e-7)
         {
            trades[j].close_msc=d.time_msc;
            trades[j].day_pnl_at_close=NormalizeDouble(running,2);
         }
      }
      else { why="Reversal unsupported"; return false; }
      trades[j].net+=d.net;
   }
   info.realized_pnl=NormalizeDouble(running,2);
   // Reconcile unfinished intraday positions against the live position list.
   // A still-open position is not a completed trade or a rule-B loss.
   int matched_open=0;
   const int live_count=PositionsTotal();
   for(int j=0;j<ArraySize(trades);j++)
   {
      double outstanding=trades[j].entered-trades[j].exited;
      if(trades[j].entered<=0 || outstanding<-1e-7)
         { why="Position not fully reconciled"; return false; }
      if(outstanding>1e-7)
      {
         bool matched=false;
         for(int k=0;k<live_count;k++)
         {
            ulong ticket=PositionGetTicket(k);
            if(ticket==0) { why="Open position list changed"; return false; }
            long identifier; double live_volume;
            if(!PositionGetInteger(POSITION_IDENTIFIER,identifier) ||
               !PositionGetDouble(POSITION_VOLUME,live_volume))
               { why="Open position data unavailable"; return false; }
            if((ulong)identifier!=trades[j].position_id) continue;
            if(!ValidNumber(live_volume) || MathAbs(live_volume-outstanding)>1e-7 || trades[j].close_msc>0)
               { why="Open position volume mismatch"; return false; }
            matched=true; matched_open++; break;
         }
         if(!matched) { why="Open position history mismatch"; return false; }
         continue;
      }
      if(trades[j].close_msc<=0) { why="Position closure missing"; return false; }
      info.trades++; double pnl=NormalizeDouble(trades[j].net,2);
      if(pnl>=0) continue;
      info.gross_losses-=pnl;
      datetime closed=(datetime)(trades[j].close_msc/1000);
      double eur_loss;
      if(!HistoricalLossEUR(-pnl,closed,eur_loss)) { why="EUR/USD history unavailable"; return false; }
      bool qualifies=(eur_loss>=g_profile.threshold_eur); if(qualifies) info.losers++;
      loss_report+=StringFormat("\nPosition %I64u | closed %s | %s %.2f | day %.2f | EUR %.2f | %s",
          trades[j].position_id,TimeToString(closed,TIME_DATE|TIME_SECONDS),g_currency,pnl,
          trades[j].day_pnl_at_close,eur_loss,(qualifies ? "SL (all day)" : "Below threshold"));
   }
   if(matched_open!=live_count || PositionsTotal()!=live_count)
      { why="Open position history mismatch / overnight position"; return false; }
   info.gross_losses=NormalizeDouble(info.gross_losses,2);
   return true;
}

// Native indicator-compatible CFD risk and margin estimates. Trading
// calculation APIs OrderCalcProfit/OrderCalcMargin are not available here.
int VolumeDigits(const double step)
{
   for(int d=0;d<=8;d++) if(MathAbs(step-NormalizeDouble(step,d))<1e-10) return d;
   return 8;
}
bool CostConversion(const string currency,const datetime now,double &rate)
{
   rate=0.0;
   if(currency==g_currency) { rate=1.0; return true; }
   if(currency=="") return false;
   for(int pass=0;pass<2;pass++)
   {
      bool selected=(pass==0); int count=SymbolsTotal(selected);
      for(int i=0;i<count;i++)
      {
         string symbol=SymbolName(i,selected);
         string base=SymbolInfoString(symbol,SYMBOL_CURRENCY_BASE),quote=SymbolInfoString(symbol,SYMBOL_CURRENCY_PROFIT);
         bool direct=(base==currency && quote==g_currency),inverse=(base==g_currency && quote==currency);
         if(!direct && !inverse) continue;
         long mode;
         if(!SymbolInfoInteger(symbol,SYMBOL_TRADE_CALC_MODE,mode) ||
            (mode!=SYMBOL_CALC_MODE_FOREX && mode!=SYMBOL_CALC_MODE_FOREX_NO_LEVERAGE)) continue;
         if(!selected && !SymbolSelect(symbol,true)) continue;
         MqlTick tick;
         if(!SymbolInfoTick(symbol,tick) || !ValidNumber(tick.bid) || !ValidNumber(tick.ask) ||
            tick.bid<=0 || tick.ask<tick.bid || tick.time<=0 || now-tick.time>60 || tick.time-now>5) continue;
         rate=MathMax(rate,direct ? tick.ask : 1.0/tick.bid);
      }
      if(rate>0 && ValidNumber(rate)) return true;
   }
   return false;
}
bool ReadContractRisk(const datetime now,RiskMarket &m,string &why)
{
   long mode,leverage=AccountInfoInteger(ACCOUNT_LEVERAGE);
   double contract,initial,maintenance,tick_loss,tick_profit;
   if(!SymbolInfoInteger(RISK_SYMBOL,SYMBOL_TRADE_CALC_MODE,mode) ||
      (mode!=SYMBOL_CALC_MODE_CFD && mode!=SYMBOL_CALC_MODE_CFDLEVERAGE && mode!=SYMBOL_CALC_MODE_CFDINDEX))
      { why="Unsupported DAX contract mode"; return false; }
   if(!SymbolInfoDouble(RISK_SYMBOL,SYMBOL_TRADE_CONTRACT_SIZE,contract) ||
      !SymbolInfoDouble(RISK_SYMBOL,SYMBOL_MARGIN_INITIAL,initial) ||
      !SymbolInfoDouble(RISK_SYMBOL,SYMBOL_MARGIN_MAINTENANCE,maintenance) ||
      !SymbolInfoDouble(RISK_SYMBOL,SYMBOL_TRADE_TICK_VALUE_LOSS,tick_loss) ||
      !SymbolInfoDouble(RISK_SYMBOL,SYMBOL_TRADE_TICK_VALUE_PROFIT,tick_profit) ||
      !ValidNumber(contract) || contract<=0 || !ValidNumber(initial) || initial<0 ||
      !ValidNumber(maintenance) || maintenance<0 || !ValidNumber(tick_loss) ||
      !ValidNumber(tick_profit) || tick_loss<=0 || tick_profit<=0)
      { why="Missing contract / tick values"; return false; }
   double profit_fx,margin_fx;
   if(!CostConversion(SymbolInfoString(RISK_SYMBOL,SYMBOL_CURRENCY_PROFIT),now,profit_fx) ||
      !CostConversion(SymbolInfoString(RISK_SYMBOL,SYMBOL_CURRENCY_MARGIN),now,margin_fx))
      { why="Currency conversion unavailable"; return false; }
   double reported_loss=MathMax(tick_loss,tick_profit)/m.tick_size;
   m.loss_per_price_unit=MathMax(contract*profit_fx,reported_loss);
   double bi,bm,si,sm;
   if(!SymbolInfoMarginRate(RISK_SYMBOL,ORDER_TYPE_BUY,bi,bm) ||
      !SymbolInfoMarginRate(RISK_SYMBOL,ORDER_TYPE_SELL,si,sm) ||
      !ValidNumber(bi) || !ValidNumber(bm) || !ValidNumber(si) || !ValidNumber(sm) ||
      bi<=0 || si<=0 || bm<0 || sm<0) { why="Margin rates unavailable"; return false; }
   double rate=MathMax(MathMax(bi,si),MathMax(bm,sm));
   double base=contract*m.ask;
   if(mode==SYMBOL_CALC_MODE_CFDLEVERAGE)
   {
      if(leverage<=0) { why="Account leverage unavailable"; return false; }
      base/=(double)leverage;
   }
   else if(mode==SYMBOL_CALC_MODE_CFDINDEX)
      base*=MathMax(contract,reported_loss); // preserve v1.10 conservative estimate
   if(initial>0) base=MathMax(initial,maintenance);
   else base=MathMax(base,maintenance);
   m.margin_per_lot=base*rate*margin_fx*1.05;
   if(!ValidNumber(m.loss_per_price_unit) || m.loss_per_price_unit<=0 ||
      !ValidNumber(m.margin_per_lot) || m.margin_per_lot<=0)
      { why="Invalid loss / margin estimate"; return false; }
   return true;
}
bool ReadMarket(const datetime now,const double observed_cost,RiskMarket &m,string &why)
{
   ZeroMemory(m); MqlTick tick;
   if(!SymbolInfoTick(RISK_SYMBOL,tick) || !ValidNumber(tick.bid) || !ValidNumber(tick.ask) ||
      tick.bid<=0 || tick.ask<tick.bid || tick.time<=0 || now-tick.time>15 || tick.time-now>5)
      { why="No fresh DAX quote"; return false; }
   long mode,orders,stops;
   if(!SymbolInfoInteger(RISK_SYMBOL,SYMBOL_TRADE_MODE,mode) || mode!=SYMBOL_TRADE_MODE_FULL ||
      !SymbolInfoInteger(RISK_SYMBOL,SYMBOL_ORDER_MODE,orders) || (orders & SYMBOL_ORDER_MARKET)==0 ||
      (orders & SYMBOL_ORDER_SL)==0 || !SymbolInfoInteger(RISK_SYMBOL,SYMBOL_TRADE_STOPS_LEVEL,stops) || stops<0)
      { why="DAX trade / stop unavailable"; return false; }
   double limit;
   if(!SymbolInfoDouble(RISK_SYMBOL,SYMBOL_TRADE_TICK_SIZE,m.tick_size) ||
      !SymbolInfoDouble(RISK_SYMBOL,SYMBOL_POINT,m.point) ||
      !SymbolInfoDouble(RISK_SYMBOL,SYMBOL_VOLUME_MIN,m.min_volume) ||
      !SymbolInfoDouble(RISK_SYMBOL,SYMBOL_VOLUME_MAX,m.max_volume) ||
      !SymbolInfoDouble(RISK_SYMBOL,SYMBOL_VOLUME_STEP,m.step) ||
      !SymbolInfoDouble(RISK_SYMBOL,SYMBOL_VOLUME_LIMIT,limit))
      { why="Contract specifications unavailable"; return false; }
   if(!ValidNumber(m.tick_size) || !ValidNumber(m.point) || !ValidNumber(m.step) ||
      !ValidNumber(m.min_volume) || !ValidNumber(m.max_volume) || !ValidNumber(limit) ||
      m.tick_size<=0 || m.point<=0 || m.min_volume<=0 || m.max_volume<m.min_volume || m.step<=0 || limit<0)
      { why="Invalid contract specifications"; return false; }
   if(limit>0) m.max_volume=MathMin(m.max_volume,limit);
   if(MathAbs(m.min_volume/m.step-MathRound(m.min_volume/m.step))>1e-7 || m.max_volume/m.step>1e9)
      { why="Unsupported broker volume grid"; return false; }
   m.bid=tick.bid; m.ask=tick.ask; m.stop_distance=(double)stops*m.point;
   m.margin_free=AccountInfoDouble(ACCOUNT_MARGIN_FREE);
   m.cost_per_lot=MathMax(g_profile.fees_per_lot,observed_cost);
   m.volume_digits=(int)MathMax(1,VolumeDigits(m.step));
   return ValidNumber(m.margin_free) && ValidNumber(m.cost_per_lot) && ReadContractRisk(now,m,why);
}
// Returns 1 if reference order fits, 0 if unsafe, -1 if invalid calculation.
int Fits(const RiskMarket &m,const double sl,const double volume,const double allowance)
{
   if(!ValidNumber(volume) || !ValidNumber(allowance)) return -1;
   if(volume<m.min_volume-1e-9 || volume>m.max_volume+1e-9 || allowance<=0 || m.margin_free<=0 ||
      MathAbs(volume/m.step-MathRound(volume/m.step))>1e-7) return 0;
   double buy_stop=MathFloor((m.ask-sl)/m.tick_size+1e-8)*m.tick_size;
   double sell_stop=MathCeil((m.bid+sl)/m.tick_size-1e-8)*m.tick_size;
   if(buy_stop<=0 || sell_stop<=m.bid) return -1;
   if(buy_stop>=m.bid || sell_stop<=m.ask || m.bid-buy_stop+1e-8<m.stop_distance || sell_stop-m.ask+1e-8<m.stop_distance) return 0;
   double buy_exit=MathFloor((buy_stop-g_profile.slippage)/m.tick_size+1e-8)*m.tick_size;
   double sell_exit=MathCeil((sell_stop+g_profile.slippage)/m.tick_size-1e-8)*m.tick_size;
   if(buy_exit<=0 || !ValidNumber(buy_exit) || !ValidNumber(sell_exit)) return -1;
   double risk=volume*(MathMax(m.ask-buy_exit,sell_exit-m.bid)*m.loss_per_price_unit+m.cost_per_lot);
   double margin=volume*m.margin_per_lot;
   if(!ValidNumber(risk) || !ValidNumber(margin) || risk<=0 || margin<=0) return -1;
   return (risk<=allowance && margin+risk<=m.margin_free) ? 1 : 0;
}
// Downward 0.1-lot sheet rounding, then downward broker-grid rounding.
// A coarser broker grid is authoritative; never round up to minimum lots.
double RoundLots(const RiskMarket &m,const double raw)
{
   if(!ValidNumber(raw) || raw<=0) return 0;
   double cap=MathMin(raw,m.max_volume);
   if(m.step<0.1-1e-10) cap=MathFloor(cap*10.0+1e-8)/10.0;
   double v=NormalizeDouble(MathFloor(cap/m.step+1e-8)*m.step,m.volume_digits);
   if(v>raw+1e-9 || v>m.max_volume+1e-9 || v<m.min_volume-1e-9) return 0;
   return v;
}
// Native reference-volume calculation, used for the locked plan and live caps.
bool CalculateFixedLots(const RiskMarket &m,const double allowance,double &m1,double &m5,string &why)
{
   m1=0; m5=0;
   if(allowance<=0) return true;
   // First match the sheet formula, then apply broker stops, margin and grid.
   double cost=(M1_SL+g_profile.slippage)*m.loss_per_price_unit+m.cost_per_lot;
   if(!ValidNumber(cost) || cost<=0) { why="Risk estimate failed"; return false; }
   double sheet_cap=MathFloor(allowance/cost*10.0+1e-8)/10.0;
   double cap=RoundLots(m,sheet_cap);
   if(cap<=0) { why="Reference volume below broker minimum"; return false; }
   long lo=(long)MathRound(m.min_volume/m.step),hi=(long)MathFloor(cap/m.step+1e-8),best=0;
   while(lo<=hi)
   {
      long mid=lo+(hi-lo)/2; double v=NormalizeDouble(mid*m.step,m.volume_digits);
      int result=Fits(m,M1_SL,v,allowance);
      if(result<0) { why="Risk / margin estimate failed"; return false; }
      if(result==1) { best=mid; lo=mid+1; } else hi=mid-1;
   }
   if(best<=0) { why="No feasible M1 volume at current quote"; return false; }
   m1=RoundLots(m,best*m.step);
   m5=RoundLots(m,m1/2.0);
   if(m1<=0 || m5<=0) { why="M1 / M5 volume below broker minimum"; return false; }
   int f1=Fits(m,M1_SL,m1,allowance),f5=Fits(m,M5_SL,m5,allowance);
   if(f1!=1 || f5!=1) { why="M1 / M5 reference risk or margin unavailable"; return false; }
   return true;
}

// Fixed plan: read/write under exclusive common-file access, same account,
// server and Prague date. Never replace a locked positive lot with a new one.
bool ValidPlan(const DailyPlan &p,const int day,string &why)
{
   if(p.magic!=PLAN_MAGIC || p.day!=day || p.phase!=g_profile.phase || p.divisor!=g_profile.max_losses ||
      p.threshold!=g_profile.threshold_eur || p.initial!=g_initial || p.reserve!=g_reserve ||
      p.fees!=g_profile.fees_per_lot || p.slippage!=g_profile.slippage ||
      !ValidNumber(p.start_balance) || p.start_balance<=0 || !ValidNumber(p.budget) || p.budget<0 ||
      MathAbs(p.budget-ModelBudget(p.start_balance,(FTMOPhase)p.phase))>MONEY_TOL ||
      !ValidNumber(p.gross_losses) || p.gross_losses<0 || p.trades<0 || p.losers<0 || p.losers>p.trades ||
      (p.breached!=0 && p.breached!=1) || p.locked_at<=0 ||
      !ValidNumber(p.point_value) || p.point_value<0 || !ValidNumber(p.estimated_cost) || p.estimated_cost<0 ||
      !ValidNumber(p.volume_step) || p.volume_step<0 || !ValidNumber(p.lot_m1) || !ValidNumber(p.lot_m5) ||
      p.lot_m1<0 || p.lot_m5<0 || p.lot_m5>p.lot_m1/2.0+1e-9 ||
      (p.budget>0 && (p.point_value<=0 || p.volume_step<=0 || p.lot_m1<=0 || p.lot_m5<=0)) ||
      (p.budget<=0 && (p.lot_m1!=0 || p.lot_m5!=0)))
      { why="Daily plan / profile mismatch"; return false; }
   if(p.budget>0 && (MathAbs(p.lot_m1/p.volume_step-MathRound(p.lot_m1/p.volume_step))>1e-7 ||
                    MathAbs(p.lot_m5/p.volume_step-MathRound(p.lot_m5/p.volume_step))>1e-7))
      { why="Daily plan volume grid mismatch"; return false; }
   return true;
}
bool WritePlan(const int h,DailyPlan &p)
{
   if(!FileSeek(h,0,SEEK_SET) || FileWriteStruct(h,p)!=sizeof(p)) return false;
   FileFlush(h); return FileSize(h)==sizeof(p);
}
bool ReadLockedPlan(const int day,DailyPlan &p,string &why)
{
   int h=FileOpen(PlanFile(day),FILE_READ|FILE_BIN|FILE_COMMON);
   if(h==INVALID_HANDLE) { why="Daily plan unavailable"; return false; }
   bool ok=(FileSize(h)==sizeof(p) && FileReadStruct(h,p)==sizeof(p));
   FileClose(h);
   if(!ok) { why="Daily plan corrupt"; return false; }
   return ValidPlan(p,day,why);
}
// Check the v1.10 daily state before migration. Its loss COUNT used the old
// rule; reconstruct the new count from the full day history, not that count.
bool CheckLegacy(const int day,const DayInfo &info,string &why)
{
   string path=LegacyFile(day);
   if(!FileIsExist(path,FILE_COMMON)) return true;
   int h=FileOpen(path,FILE_READ|FILE_BIN|FILE_COMMON);
   if(h==INVALID_HANDLE) { why="Legacy daily state unavailable"; return false; }
   LegacyState old;
   bool ok=(FileSize(h)==sizeof(old) && FileReadStruct(h,old)==sizeof(old)); FileClose(h);
   if(!ok || old.magic!=LEGACY_MAGIC || old.day!=day || old.phase!=g_profile.phase ||
      old.planned<1 || !ValidNumber(old.start_balance) || !ValidNumber(old.budget) ||
      !ValidNumber(old.gross_losses) || old.gross_losses<0 || old.trades<0 || old.losers<0 || old.losers>old.trades ||
      MathAbs(old.start_balance-info.start_balance)>MONEY_TOL ||
      MathAbs(old.budget-ModelBudget(info.start_balance,(FTMOPhase)g_profile.phase))>MONEY_TOL ||
      old.trades>info.trades || old.gross_losses>info.gross_losses+MONEY_TOL)
      { why="Legacy state / history mismatch"; return false; }
   return true;
}
// Returns a locked plan, creating it once from the verified midnight balance.
// The saved plan locks the midnight balance and phase budget; live lots are recalculated.
bool LoadOrCreatePlan(const int day,const datetime now,const DayInfo &info,const double balance,
                      const double equity,const int positions,const int orders,DailyPlan &p,string &why)
{
   string path=PlanFile(day);
   // Precompute a new plan before opening a file; transient quote errors must
   // not leave an empty file that looks like a corrupt locked plan.
   DailyPlan candidate; ZeroMemory(candidate);
   if(!FileIsExist(path,FILE_COMMON))
   {
      if(!CheckLegacy(day,info,why)) return false;
      candidate.magic=PLAN_MAGIC; candidate.day=day; candidate.phase=g_profile.phase;
      candidate.divisor=g_profile.max_losses; candidate.start_balance=info.start_balance;
      candidate.budget=ModelBudget(info.start_balance,(FTMOPhase)g_profile.phase);
      candidate.threshold=g_profile.threshold_eur; candidate.initial=g_initial; candidate.reserve=g_reserve;
      candidate.fees=g_profile.fees_per_lot; candidate.slippage=g_profile.slippage;
      candidate.locked_at=(long)now; candidate.trades=info.trades; candidate.losers=info.losers;
      candidate.gross_losses=info.gross_losses;
      if(candidate.budget>0)
      {
         RiskMarket m;
         if(!ReadMarket(now,info.observed_cost_per_lot,m,why)) { if(why=="") why="Market unavailable"; return false; }
         double allowance=InitialEntryRisk(candidate);
         // Reference plan at the start-of-day balance, not margin already
         // consumed by an existing trade or pending order. Live margin is
         // still checked separately for diagnostics; never place orders here.
         if(positions>0 || orders>0) m.margin_free=info.start_balance;
         if(!CalculateFixedLots(m,allowance,candidate.lot_m1,candidate.lot_m5,why)) return false;
         candidate.point_value=m.loss_per_price_unit; candidate.estimated_cost=m.cost_per_lot;
         candidate.volume_step=m.step;
      }
      double floor=SafetyFloor(candidate);
      if(info.start_balance+info.lowest_realized_pnl<=floor || equity<=floor) candidate.breached=1;
      if(!ValidPlan(candidate,day,why)) return false;
   }
   // Reject a snapshot if any trade/account change occurred while preparing it.
   if(AccountKey()!=g_profile_identity || AccountInfoString(ACCOUNT_CURRENCY)!=g_currency ||
      PositionsTotal()!=positions || OrdersTotal()!=orders || MathAbs(AccountInfoDouble(ACCOUNT_BALANCE)-balance)>MONEY_TOL ||
      (positions==0 && MathAbs(AccountInfoDouble(ACCOUNT_EQUITY)-equity)>MONEY_TOL))
      { why="Account changed; refreshing"; return false; }
   int h=FileOpen(path,FILE_READ|FILE_WRITE|FILE_BIN|FILE_COMMON);
   if(h==INVALID_HANDLE) { why="Daily state unavailable"; return false; }
   bool ok=false,changed=false;
   if(FileSize(h)==0 && candidate.magic==PLAN_MAGIC)
   {
      p=candidate; changed=true; ok=true;
   }
   else if(FileSize(h)==sizeof(p) && FileReadStruct(h,p)==sizeof(p))
   {
      if(!ValidPlan(p,day,why)) ok=false;
      else if(MathAbs(p.start_balance-info.start_balance)>MONEY_TOL || info.trades<p.trades ||
         info.gross_losses+MONEY_TOL<p.gross_losses || info.losers<p.losers)
         why="Daily state / history mismatch";
      else
      {
         changed=(p.trades!=info.trades || p.losers!=info.losers || info.gross_losses>p.gross_losses);
         p.trades=info.trades; p.losers=info.losers; p.gross_losses=MathMax(p.gross_losses,info.gross_losses);
         double floor=SafetyFloor(p);
         if(p.breached==0 && (p.start_balance+info.lowest_realized_pnl<=floor || equity<=floor))
            { p.breached=1; changed=true; }
         ok=true;
      }
   }
   else why="Daily state corrupt";
   if(ok && changed && !WritePlan(h,p)) { why="Daily state write failed"; ok=false; }
   FileClose(h); return ok;
}
// Persist a safety breach observed while a trade is open. Never clears a latch.
bool MarkBreach(const int day,DailyPlan &p,string &why)
{
   int h=FileOpen(PlanFile(day),FILE_READ|FILE_WRITE|FILE_BIN|FILE_COMMON);
   if(h==INVALID_HANDLE) { why="Safety state unavailable"; return false; }
   bool ok=(FileSize(h)==sizeof(p) && FileReadStruct(h,p)==sizeof(p));
   if(ok) ok=ValidPlan(p,day,why);
   if(ok && p.breached==0) { p.breached=1; ok=WritePlan(h,p); }
   FileClose(h); if(!ok && why=="") why="Safety state write failed";
   return ok;
}

// Exactly two black labels. Safety diagnostics go to the Experts log,
// never to a third chart label. No custom indicator title.
string LabelName(const int row) { return PREFIX+"FIXED_"+IntegerToString(row); }
void DeleteLabel(const string name)
{
   if(ObjectFind(0,name)>=0 && ObjectDelete(0,name)) g_dirty=true;
}
void SetLabel(const int row,const string text,const string tooltip)
{
   string name=LabelName(row);
   bool bottom=(InpLabelPosition==CORNER_LEFT_LOWER || InpLabelPosition==CORNER_RIGHT_LOWER);
   bool right=(InpLabelPosition==CORNER_RIGHT_UPPER || InpLabelPosition==CORNER_RIGHT_LOWER);
   ENUM_ANCHOR_POINT anchor=ANCHOR_LEFT_UPPER;
   if(bottom) anchor=(right ? ANCHOR_RIGHT_LOWER : ANCHOR_LEFT_LOWER);
   else if(right) anchor=ANCHOR_RIGHT_UPPER;
   if(ObjectFind(0,name)<0)
   {
      if(!ObjectCreate(0,name,OBJ_LABEL,0,0,0)) return;
      g_dirty=true;
      ObjectSetInteger(0,name,OBJPROP_CORNER,InpLabelPosition);
      ObjectSetInteger(0,name,OBJPROP_ANCHOR,anchor);
      ObjectSetInteger(0,name,OBJPROP_XDISTANCE,10);
      ObjectSetInteger(0,name,OBJPROP_FONTSIZE,10);
      ObjectSetString(0,name,OBJPROP_FONT,"Arial");
      ObjectSetInteger(0,name,OBJPROP_SELECTABLE,false);
      ObjectSetInteger(0,name,OBJPROP_SELECTED,false);
      ObjectSetInteger(0,name,OBJPROP_HIDDEN,true);
      ObjectSetInteger(0,name,OBJPROP_BACK,false);
   }
   int y=12+18*(bottom ? 1-row : row);
   if(ObjectGetInteger(0,name,OBJPROP_YDISTANCE)!=y)
      { ObjectSetInteger(0,name,OBJPROP_YDISTANCE,y); g_dirty=true; }
   long desired=(long)clrBlack;
   if(ObjectGetInteger(0,name,OBJPROP_COLOR)!=desired)
      { ObjectSetInteger(0,name,OBJPROP_COLOR,desired); g_dirty=true; }
   if(ObjectGetString(0,name,OBJPROP_TEXT)!=text)
      { ObjectSetString(0,name,OBJPROP_TEXT,text); g_dirty=true; }
   if(ObjectGetString(0,name,OBJPROP_TOOLTIP)!=tooltip)
      { ObjectSetString(0,name,OBJPROP_TOOLTIP,tooltip); g_dirty=true; }
}
void RedrawIfChanged() { if(g_dirty) { ChartRedraw(); g_dirty=false; } }
string FormatSL(const double sl)
{
   string s=DoubleToString(sl,2);
   while(StringLen(s)>0 && StringSubstr(s,StringLen(s)-1)=="0")
      s=StringSubstr(s,0,StringLen(s)-1);
   if(StringLen(s)>0 && StringSubstr(s,StringLen(s)-1)==".")
      s=StringSubstr(s,0,StringLen(s)-1);
   return s;
}
void DisplayRows(const string m1,const string m5,const string status,const string tooltip)
{
   bool has_status=(status!="");
   SetLabel(0,"M1 (SL "+FormatSL(M1_SL)+"): "+m1,tooltip);
   SetLabel(1,"M5 (SL "+FormatSL(M5_SL)+"): "+m5,tooltip);
   DeleteLabel(LabelName(2));
   if(g_last_status!=status)
   {
      if(has_status) Print("FTMO Risk & Volume v1.15: ",status);
      else Print("FTMO Risk & Volume v1.15: conservative reference volumes available");
      g_last_status=status;
   }
   RedrawIfChanged();
}
void ShowUnavailable(const string why)
{
   DisplayRows("--","--","WARNING: "+why,"No verified daily volume available. See Experts log.");
}
// Conservative estimate of additional equity loss if open DAX positions
// hit their stops. Pending orders and non-DAX / unprotected positions have
// unverified risk; no extra entry volume is offered in those cases.
// No unrealized gains are credited to the personal daily allowance.
bool ProjectOpenStopEquity(const RiskMarket &m,const double equity,
                           const int positions,const int orders,double &projected,string &why)
{
   projected=equity;
   if(orders>0) { why="Pending orders: additional risk unverified"; return false; }
   for(int i=0;i<positions;i++)
   {
      ulong ticket=PositionGetTicket(i);
      if(ticket==0 || PositionGetString(POSITION_SYMBOL)!=RISK_SYMBOL)
         { why="Open position risk unverified"; return false; }
      long type; double vol,sl;
      if(!PositionGetInteger(POSITION_TYPE,type) ||
         !PositionGetDouble(POSITION_VOLUME,vol) ||
         !PositionGetDouble(POSITION_SL,sl) ||
         !ValidNumber(vol) || vol<=0 || !ValidNumber(sl) || sl<=0)
         { why="Open position missing a verified stop"; return false; }
      double exit=0,dist=0;
      if(type==POSITION_TYPE_BUY && sl<m.bid)
      {
         exit=MathFloor((sl-g_profile.slippage)/m.tick_size+1e-8)*m.tick_size;
         dist=m.bid-exit;
      }
      else if(type==POSITION_TYPE_SELL && sl>m.ask)
      {
         exit=MathCeil((sl+g_profile.slippage)/m.tick_size-1e-8)*m.tick_size;
         dist=exit-m.ask;
      }
      else { why="Open position stop invalid or crossed"; return false; }
      if(!ValidNumber(exit) || exit<=0 || !ValidNumber(dist) || dist<0)
         { why="Open stop valuation failed"; return false; }
      double reserve=vol*(dist*m.loss_per_price_unit+m.cost_per_lot);
      if(!ValidNumber(reserve) || reserve<0) { why="Open stop valuation failed"; return false; }
      projected-=reserve;
   }
   if(PositionsTotal()!=positions || OrdersTotal()!=orders || !ValidNumber(projected))
      { why="Open exposure changed; refreshing"; return false; }
   return true;
}
void ShowDynamic(const DailyPlan &p,const DayInfo &info,const double equity,
                 const double allowance,const double lot1,const double lot5,
                 const int digits,const string status)
{
   string tooltip=StringFormat("FTMO %I64d | %s | %s | experimental conservative risk\n"
      "Midnight balance: %.2f | Personal target: %.2f | Personal loss: %.2f\n"
      "Realized today: %.2f | Realized peak: %.2f | Equity: %.2f | Safety floor: %.2f\n"
      "Morning risk cap: %.2f | Next-entry risk: %.2f | Phase daily budget: %.2f\n"
      "Closed trades: %d | Qualifying losses: %d/%d (>= EUR %.2f)\n"
      "Reference SLs only. Check actual stop, available margin and costs. Indicator does not block or close trades.",
      g_profile.login,g_currency,EnumToString((FTMOPhase)p.phase),p.start_balance,
      PersonalProfitTarget(),PersonalLossLimit(),info.realized_pnl,info.highest_realized_pnl,
      equity,SafetyFloor(p),InitialEntryRisk(p),allowance,p.budget,info.trades,info.losers,
      p.divisor,p.threshold);
   if(status!="") tooltip+="\n"+status;
   DisplayRows(DoubleToString(lot1,digits)+" lots",DoubleToString(lot5,digits)+" lots",status,tooltip);
}
string HardSafetyStatus(const DailyPlan &p,const DayInfo &info,const double balance,const double equity)
{
   if(p.budget<=0) return "NO NEW ENTRY: zero budget / phase target";
   if(p.breached!=0 || equity<=SafetyFloor(p)) return "NO NEW ENTRY: equity loss limit reached";
   if(info.highest_realized_pnl>=PersonalProfitTarget()) return "NO NEW ENTRY: daily profit target reached";
   if(info.losers>=p.divisor) return StringFormat("NO NEW ENTRY: %d/%d qualifying losses",info.losers,p.divisor);
   if(TargetReached(balance)) return "NO NEW ENTRY: phase target reached";
   return "";
}
void UpdateDisplay()
{
   string why="";
   if(_Symbol!=RISK_SYMBOL) { ShowUnavailable("Use GER40.cash chart"); return; }
   string server_name=AccountInfoString(ACCOUNT_SERVER); StringToUpper(server_name);
   if(StringFind(server_name,"FTMO")<0) { ShowUnavailable("FTMO server required"); return; }
   g_currency=AccountInfoString(ACCOUNT_CURRENCY);
   if((g_currency!="USD" && g_currency!="EUR") || AccountInfoInteger(ACCOUNT_LOGIN)<=0 ||
      MathAbs(AccountInfoDouble(ACCOUNT_CREDIT))>MONEY_TOL)
      { ShowUnavailable("USD/EUR FTMO account required; no credit"); return; }
   datetime now,start; int day;
   if(!GetTradingDay(now,start,day,why)) { ShowUnavailable(why); return; }
   bool save_profile=false;
   if(!ResolveProfile(day,save_profile,why)) { ShowUnavailable(why); return; }
   double balance=AccountInfoDouble(ACCOUNT_BALANCE),equity=AccountInfoDouble(ACCOUNT_EQUITY);
   if(!ValidNumber(balance) || !ValidNumber(equity) || balance<=0)
      { ShowUnavailable("Account values unavailable"); return; }
   const int positions=PositionsTotal(),orders=OrdersTotal();
   if(positions==0 && MathAbs(balance-equity)>MONEY_TOL)
      { ShowUnavailable("Account equity not reconciled"); return; }
   DayInfo info; string loss_report;
   if(!ReadDayHistory(start,now,balance,info,why,loss_report))
      { ShowUnavailable(why); return; } // Never offer stale positive lots.
   if(AccountKey()!=g_profile_identity || AccountInfoString(ACCOUNT_CURRENCY)!=g_currency ||
      PositionsTotal()!=positions || OrdersTotal()!=orders ||
      MathAbs(AccountInfoDouble(ACCOUNT_BALANCE)-balance)>MONEY_TOL)
      { ShowUnavailable("Account changed; refreshing"); return; }
   if(save_profile && !SaveProfile(why)) { ShowUnavailable(why); return; }
   DailyPlan p;
   if(!LoadOrCreatePlan(day,now,info,balance,equity,positions,orders,p,why))
      { ShowUnavailable(why); return; }
   string audit=StringFormat("Day %d | %d closed trades | %d qualifying losses | %s %.2f realized",
      day,info.trades,info.losers,g_currency,info.realized_pnl)+loss_report;
   if(g_last_loss_report!=audit)
      { Print("FTMO Risk & Volume v1.15: ",audit); g_last_loss_report=audit; }
   string status=HardSafetyStatus(p,info,balance,equity);
   double allowance=0,lot1=0,lot5=0;
   int digits=(int)MathMax(2,VolumeDigits(p.volume_step>0 ? p.volume_step : 0.1));
   if(status=="")
   {
      RiskMarket m;
      double projected=equity;
      if(!ReadMarket(now,info.observed_cost_per_lot,m,why))
         status="NO NEW ENTRY: "+(why=="" ? "Market data unavailable" : why);
      else if(!ProjectOpenStopEquity(m,equity,positions,orders,projected,why))
         status="NO NEW ENTRY: "+why;
      else
      {
         // The stricter of the personal floor, FTMO floors and phase
         // budget applies. Cap by realized balance as well as stop equity.
         double room=MathMax(0.0,MathMin(balance,projected)-SafetyFloor(p));
         allowance=MathMin(InitialEntryRisk(p),room);
         // Round DOWN to cents. Native lot calculation rounds DOWN again.
         allowance=MathFloor(MathMax(0.0,allowance)*100.0)/100.0;
         digits=(int)MathMax(2,m.volume_digits);
         if(allowance<=0)
            status="NO NEW ENTRY: no remaining risk";
         else if(!CalculateFixedLots(m,allowance,lot1,lot5,why))
            { lot1=0; lot5=0; status="NO NEW ENTRY: "+why; }
      }
   }
   // Recheck account snapshot before offering a positive volume.
   double fresh_equity=AccountInfoDouble(ACCOUNT_EQUITY);
   if(AccountKey()!=g_profile_identity || AccountInfoString(ACCOUNT_CURRENCY)!=g_currency ||
      PositionsTotal()!=positions || OrdersTotal()!=orders ||
      MathAbs(AccountInfoDouble(ACCOUNT_BALANCE)-balance)>MONEY_TOL ||
      !ValidNumber(fresh_equity))
      { ShowUnavailable("Account changed; refreshing"); return; }
   if(fresh_equity<=SafetyFloor(p) && p.breached==0)
   {
      if(!MarkBreach(day,p,why)) { ShowUnavailable(why); return; }
      status="NO NEW ENTRY: equity loss limit reached";
   }
   if(status=="" && fresh_equity+MONEY_TOL<equity)
      status="NO NEW ENTRY: equity changed during sizing; refreshing";
   if(status!="") { lot1=0; lot5=0; allowance=0; }
   ShowDynamic(p,info,fresh_equity,allowance,lot1,lot5,digits,status);
}

// Check changes on ticks and timer, but throttle expensive history scans.
void RefreshDisplayIfNeeded()
{
   static bool sampled=false,last_connected=false;
   static long last_login=0;
   static string last_server="";
   static int last_positions=-1,last_orders=-1;
   static double last_balance=0,last_equity=0;
   static ulong last_refresh=0,fast_until=0;
   ulong now=GetTickCount64(); bool connected=(bool)TerminalInfoInteger(TERMINAL_CONNECTED);
   long login=AccountInfoInteger(ACCOUNT_LOGIN); string server=AccountInfoString(ACCOUNT_SERVER);
   int positions=PositionsTotal(),orders=OrdersTotal();
   double balance=AccountInfoDouble(ACCOUNT_BALANCE),equity=AccountInfoDouble(ACCOUNT_EQUITY);
   bool flat=(positions==0 && orders==0);
   bool changed=(!sampled || connected!=last_connected || login!=last_login || server!=last_server ||
      positions!=last_positions || orders!=last_orders || balance!=last_balance || (flat && equity!=last_equity));
   if(changed) fast_until=now+5000;
   sampled=true; last_connected=connected; last_login=login; last_server=server;
   last_positions=positions; last_orders=orders; last_balance=balance; last_equity=equity;
   ulong elapsed=now-last_refresh;
   bool retry=(flat && connected && now<fast_until && StringFind(g_last_status,"WARNING")==0 && elapsed>=200);
   const ulong refresh_interval=(ulong)1000;
   if(!changed && elapsed<refresh_interval && !retry) return;
   last_refresh=now; UpdateDisplay();
}
int OnInit()
{
   if(InpSettingsAccountLogin<0) return INIT_PARAMETERS_INCORRECT;
   g_profile_identity=""; g_profile_saved=false; g_profile_report="";
   if(!SetIndexBuffer(0,g_hidden,INDICATOR_DATA)) return INIT_FAILED;
   if(!PlotIndexSetInteger(0,PLOT_SHOW_DATA,false)) return INIT_FAILED;
   // Clean obsolete v1.10 labels; leave the standard filename as short name.
   for(int i=1;i<=4;i++) DeleteLabel(PREFIX+"SL_"+IntegerToString(i));
   for(int i=0;i<3;i++) DeleteLabel(LabelName(i));
   if(!EventSetMillisecondTimer(100)) return INIT_FAILED;
   g_active=true;
   Print("FTMO Risk & Volume v1.15 initialized. File: ",MQLInfoString(MQL_PROGRAM_NAME));
   RefreshDisplayIfNeeded(); return INIT_SUCCEEDED;
}
int OnCalculate(const int rates_total,const int prev_calculated,const int begin,const double &price[])
{
   if(prev_calculated==0) ArrayInitialize(g_hidden,EMPTY_VALUE);
   else if(rates_total>prev_calculated)
      for(int i=prev_calculated;i<rates_total;i++) g_hidden[i]=EMPTY_VALUE;
   if(g_active) RefreshDisplayIfNeeded(); return rates_total;
}
void OnTimer() { if(g_active) RefreshDisplayIfNeeded(); }
void OnDeinit(const int reason)
{
   EventKillTimer();
   if(!g_active) return;
   for(int i=0;i<3;i++) ObjectDelete(0,LabelName(i));
   ChartRedraw(); g_active=false;
}
//+--------------------------------------------------------------------------+
