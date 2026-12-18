//+--------------------------------------------------------------------------+
//| FTMO Risk & Volume.mq5                                                   |
//| Author: Enrique Briceno                                                  |
//| Copyright (c) 2026 Enrique Briceno | License: MIT                        |
//| v1.20: M5 SL 20/30/40/50; display 10x MT5 lots as FTMO units.            |
//| Native indicator; no orders, external libraries or automated protection. |
//| UNCOMPILED / UNTESTED IN MT5: validate on demo before relying on.        |
//+--------------------------------------------------------------------------+
#property copyright "Copyright (c) 2026 Enrique Briceno"
#property link "https://github.com/enr1quecido/trading-tools"
#property version "1.20"
#property indicator_chart_window
#property indicator_buffers 1
#property indicator_plots 1
#property indicator_type1 DRAW_NONE
#property indicator_label1 ""
#property strict
#property description "FTMO 2-Step Risk Plan v2.0; live-balance GER40.cash reference lots. No trade execution."

enum FTMOPhase { Challenge=0, Verification=1, Funded=2 };
input ENUM_BASE_CORNER InpLabelPosition=CORNER_LEFT_LOWER; // Label position
input group "Account risk profile (save once per account)"
input long InpSettingsAccountLogin=0;            // Save settings for account login (0 = load saved)
input double InpInitialAccountSize=100000.0;      // Initial account size (account currency)
input double InpSafetyReservePercent=0.50;        // Safety reserve (% of initial size)
input FTMOPhase InpPhase=Challenge;               // FTMO phase
input int InpMaxDailyStopLosses=4;                // Maximum daily losses (hard cap 4)
input double InpStopLossThresholdEUR=0.0;         // Legacy preset field (ignored since v1.17)
input group "Trading cost allowance (account currency)"
input double InpRoundTripCostsPerLot=0.0;          // Commission + fees per lot
input double InpExtraSlippagePoints=0.0;          // Extra adverse execution distance (DAX pts)

const string RISK_SYMBOL="GER40.cash", PREFIX="FTMO_RV_IND_";
const double SL20=20.0, SL30=30.0, SL40=40.0, SL50=50.0, MONEY_TOL=0.011;
// User-confirmed display conversion only; never used for position sizing.
const double FTMO_DISPLAY_MULTIPLIER=10.0;
// Approved plan v2.0, in each account's deposit currency.
const double LARGE_ENTRY=75.0, LARGE_LOSS=150.0, LARGE_PROFIT=300.0;
const double SMALL_ENTRY=5.0, SMALL_LOSS=10.0, SMALL_PROFIT=20.0;
const double MARGIN_RISK_FRACTION=0.015, EXECUTION_ALLOWANCE=0.05;
const int PROFILE_MAGIC=26012108, LEGACY_MAGIC=26012101, OLD_PLAN_MAGIC=26012111, PLAN_MAGIC=26012117;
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
// Retain the prior DailyPlan binary layout for read-only migration.
// v1.17 uses a separate per-account, per-day state file.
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
   double volume,net,price_profit;
};
struct DayTrade
{
   ulong position_id,entry_order;
   long close_msc;
   double entered,exited,net,price_profit,day_pnl_at_close;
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
string g_currency="",g_profile_identity="";
string g_last_status="",g_last_loss_report="",g_profile_report="";
bool g_profile_saved=false,g_active=false,g_dirty=false;
double g_hidden[];

bool ValidNumber(const double n) { return MathIsValidNumber(n); }

// Only the two approved account configurations are supported. A phase or
// currency mismatch must never silently select the other account's risk.
bool ApprovedProfile(const AccountProfile &p)
{
   return (p.currency_code==1 && MathAbs(p.initial-100000.0)<=MONEY_TOL && p.phase==Challenge) ||
          (p.currency_code==2 && MathAbs(p.initial-10000.0)<=MONEY_TOL && p.phase==Funded);
}
bool LargeAccount() { return g_profile.currency_code==1; }
double PersonalEntryCap() { return LargeAccount() ? LARGE_ENTRY : SMALL_ENTRY; }
double PersonalLossLimit() { return LargeAccount() ? LARGE_LOSS : SMALL_LOSS; }
double PersonalProfitTarget() { return LargeAccount() ? LARGE_PROFIT : SMALL_PROFIT; }
int MaxDailyLosses() { return (int)MathMin(4,g_profile.max_losses); }
double UsableRiskCapital(const double balance)
{
   if(!ValidNumber(balance)) return 0.0;
   return MathMax(0.0,balance-g_equity_floor-g_reserve);
}
double CurrentEntryRisk(const double balance)
{
   double cap=MathMin(PersonalEntryCap(),MARGIN_RISK_FRACTION*UsableRiskCapital(balance));
   return MathFloor(MathMax(0.0,cap)*100.0+1e-8)/100.0;
}
double SafetyFloor(const DailyPlan &p)
{
   return MathMax(g_equity_floor+g_reserve,
          MathMax(p.start_balance-PersonalLossLimit(),p.start_balance-g_daily_limit+g_reserve));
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

// Account profile: same key and binary layout as v1.10. Daily safety
// state has a new versioned filename; old state is read-only for migration.
string AccountKey()
{
   string server=AccountInfoString(ACCOUNT_SERVER); uint hash=2166136261;
   for(int i=0;i<StringLen(server);i++) hash=(uint)((hash^(uint)StringGetCharacter(server,i))*16777619);
   return "FTMO_RV_"+IntegerToString(AccountInfoInteger(ACCOUNT_LOGIN))+"_"+StringFormat("%08X",hash);
}
string ProfileFile() { return AccountKey()+"_profile.bin"; }
string LegacyFile(const int day) { return AccountKey()+"_"+IntegerToString(day)+".bin"; }
string OldPlanFile(const int day) { return AccountKey()+"_"+IntegerToString(day)+"_fixed_v111.bin"; }
// Keep the v1.17 state filename so upgrading cannot reset the safety latch.
string PlanFile(const int day) { return AccountKey()+"_"+IntegerToString(day)+"_risk_v117.bin"; }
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
      a.max_losses==b.max_losses && // old EUR threshold deliberately ignored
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
      g_profile_identity=identity; g_profile_saved=false;
      g_last_loss_report=""; g_profile_report="";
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
         (FileIsExist(PlanFile(day),FILE_COMMON) || FileIsExist(OldPlanFile(day),FILE_COMMON) || FileIsExist(LegacyFile(day),FILE_COMMON)))
         { why="Profile locked today; load saved settings"; return false; }
      save_needed=(!exists || !SameProfile(saved,g_profile));
      if(!save_needed) g_profile_saved=true;
      else if(exists && !SameProfile(saved,g_profile)) g_profile.planned=saved.planned; // retain legacy value
   }
   else if(exists) g_profile=saved;
   else { why="Set save login to "+IntegerToString(AccountInfoInteger(ACCOUNT_LOGIN)); return false; }
   if(!ApprovedProfile(g_profile)) { why="Plan v2.0 requires 100K USD Challenge or 10K EUR Funded"; return false; }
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
bool CountedLoss(const double price_profit,const double net_profit)
{
   return NormalizeDouble(price_profit,2)<0.0 && NormalizeDouble(net_profit,2)<0.0;
}
// The legacy EUR threshold is no longer used. Count a completed position
// once if both its price P/L and its net P/L are negative. This includes
// manual losing exits and excludes price break-even exits with fees only.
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
      if(!HistoryDealGetDouble(t,DEAL_PROFIT,rows[j].price_profit) || !ValidNumber(rows[j].price_profit))
         { why="Price P/L unavailable"; return false; }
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
      trades[j].net+=d.net; trades[j].price_profit+=d.price_profit;
   }
   info.realized_pnl=NormalizeDouble(running,2);
   // Reconcile unfinished intraday positions against the live position list.
   // A still-open position is not a completed trade or a counted loss.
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
      bool qualifies=CountedLoss(trades[j].price_profit,pnl);
      if(qualifies) info.losers++;
      loss_report+=StringFormat("\nPosition %I64u | closed %s | %s %.2f | price P/L %.2f | day %.2f | %s",
          trades[j].position_id,TimeToString(closed,TIME_DATE|TIME_SECONDS),g_currency,pnl,
          trades[j].price_profit,trades[j].day_pnl_at_close,(qualifies ? "Counted loss" : "Price BE / fees only"));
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
      m.tick_size<=0 || m.point<=0 || m.step<=0 || m.min_volume<=0 || m.max_volume<m.min_volume || limit<0)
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
   double actual_price_loss=MathMax(m.ask-buy_exit,sell_exit-m.bid)*m.loss_per_price_unit;
   double reference_price_loss=sl*m.loss_per_price_unit;
   double risk=volume*MathMax(actual_price_loss+m.cost_per_lot,
                              reference_price_loss*(1.0+EXECUTION_ALLOWANCE));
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
// Calculate each reference SL independently, matching the spreadsheet.
// A zero for one distance must not erase valid lots for another.
bool CalculateOneLot(const RiskMarket &m,const double allowance,const double sl,double &lot,string &why)
{
   lot=0.0;
   if(allowance<=0) return true;
   double base=sl*m.loss_per_price_unit;
   double cost=base+MathMax(base*EXECUTION_ALLOWANCE,
                           g_profile.slippage*m.loss_per_price_unit+m.cost_per_lot);
   if(!ValidNumber(cost) || cost<=0) { why="Risk estimate failed"; return false; }
   double cap=RoundLots(m,MathFloor(allowance/cost*10.0+1e-8)/10.0);
   if(cap<=0) return true;
   long lo=(long)MathRound(m.min_volume/m.step),hi=(long)MathFloor(cap/m.step+1e-8),best=0;
   while(lo<=hi)
   {
      long mid=lo+(hi-lo)/2; double v=NormalizeDouble(mid*m.step,m.volume_digits);
      int result=Fits(m,sl,v,allowance);
      if(result<0) { why="Risk / margin estimate failed"; return false; }
      if(result==1) { best=mid; lo=mid+1; } else hi=mid-1;
   }
   if(best<=0) return true;
   lot=RoundLots(m,best*m.step);
   if(lot>0 && Fits(m,sl,lot,allowance)!=1) lot=0;
   return true;
}
bool CalculateFixedLots(const RiskMarket &m,const double allowance,double &lot20,double &lot30,double &lot40,double &lot50,string &why)
{
   lot20=0; lot30=0; lot40=0; lot50=0;
   if(!CalculateOneLot(m,allowance,SL20,lot20,why)) return false;
   if(!CalculateOneLot(m,allowance,SL30,lot30,why)) return false;
   if(!CalculateOneLot(m,allowance,SL40,lot40,why)) return false;
   if(!CalculateOneLot(m,allowance,SL50,lot50,why)) return false;
   return true;
}
// v1.17 state contains only safety data, not locked lots. Old state is
// retained separately so upgrading does not erase a previous breach.
bool ValidPlan(const DailyPlan &p,const int day,string &why)
{
   if(p.magic!=PLAN_MAGIC || p.day!=day || p.phase!=g_profile.phase || p.divisor!=MaxDailyLosses() ||
      p.threshold!=0 || p.initial!=g_initial || p.reserve!=g_reserve ||
      p.fees!=g_profile.fees_per_lot || p.slippage!=g_profile.slippage ||
      !ValidNumber(p.start_balance) || p.start_balance<=0 || p.budget!=PersonalLossLimit() ||
      !ValidNumber(p.gross_losses) || p.gross_losses<0 || p.trades<0 || p.losers<0 || p.losers>p.trades ||
      (p.breached!=0 && p.breached!=1) || p.locked_at<=0 ||
      p.point_value!=0 || p.estimated_cost!=0 || p.volume_step!=0 || p.lot_m1!=0 || p.lot_m5!=0)
      { why="Daily state / profile mismatch"; return false; }
   return true;
}
bool WritePlan(const int h,DailyPlan &p)
{
   if(!FileSeek(h,0,SEEK_SET) || FileWriteStruct(h,p)!=sizeof(p)) return false;
   FileFlush(h); return FileSize(h)==sizeof(p);
}
// Migrate today's old state read-only. Recount losses from complete history;
// preserve any previous stop latch. Never delete or overwrite old files.
bool CheckLegacy(const int day,const DayInfo &info,bool &prior_stop,string &why)
{
   prior_stop=false;
   string path=OldPlanFile(day);
   if(FileIsExist(path,FILE_COMMON))
   {
      int h=FileOpen(path,FILE_READ|FILE_BIN|FILE_COMMON);
      if(h==INVALID_HANDLE) { why="Prior safety state unavailable"; return false; }
      DailyPlan old;
      bool ok=(FileSize(h)==sizeof(old) && FileReadStruct(h,old)==sizeof(old)); FileClose(h);
      if(!ok || old.magic!=OLD_PLAN_MAGIC || old.day!=day || old.phase!=g_profile.phase ||
         old.initial!=g_initial || old.reserve!=g_reserve || old.divisor<1 ||
         !ValidNumber(old.start_balance) || MathAbs(old.start_balance-info.start_balance)>MONEY_TOL ||
         !ValidNumber(old.budget) || old.budget<0 || !ValidNumber(old.gross_losses) ||
         old.gross_losses<0 || old.trades<0 || old.trades>info.trades || old.losers<0 || old.losers>old.trades ||
         old.gross_losses>info.gross_losses+MONEY_TOL || (old.breached!=0 && old.breached!=1))
         { why="Prior safety state / history mismatch"; return false; }
      prior_stop=(old.breached!=0 || old.losers>=old.divisor);
   }
   path=LegacyFile(day);
   if(!FileIsExist(path,FILE_COMMON)) return true;
   int h=FileOpen(path,FILE_READ|FILE_BIN|FILE_COMMON);
   if(h==INVALID_HANDLE) { why="Legacy daily state unavailable"; return false; }
   LegacyState old;
   bool ok=(FileSize(h)==sizeof(old) && FileReadStruct(h,old)==sizeof(old)); FileClose(h);
   if(!ok || old.magic!=LEGACY_MAGIC || old.day!=day || old.phase!=g_profile.phase ||
      old.planned<1 || !ValidNumber(old.start_balance) || MathAbs(old.start_balance-info.start_balance)>MONEY_TOL ||
      !ValidNumber(old.budget) || old.budget<0 || !ValidNumber(old.gross_losses) || old.gross_losses<0 ||
      old.trades<0 || old.trades>info.trades || old.losers<0 || old.losers>old.trades ||
      old.gross_losses>info.gross_losses+MONEY_TOL)
      { why="Legacy state / history mismatch"; return false; }
   if(old.losers>=MaxDailyLosses()) prior_stop=true;
   return true;
}
// Create or reconcile the midnight-based daily SAFETY state. No volume is
// calculated here. Live sizing uses CurrentEntryRisk(balance) separately.
bool LoadOrCreatePlan(const int day,const datetime now,const DayInfo &info,const double balance,
                      const double equity,const int positions,const int orders,DailyPlan &p,string &why)
{
   string path=PlanFile(day);
   DailyPlan candidate; ZeroMemory(candidate);
   if(!FileIsExist(path,FILE_COMMON))
   {
      bool prior_stop=false;
      if(!CheckLegacy(day,info,prior_stop,why)) return false;
      candidate.magic=PLAN_MAGIC; candidate.day=day; candidate.phase=g_profile.phase;
      candidate.divisor=MaxDailyLosses(); candidate.start_balance=info.start_balance;
      candidate.budget=PersonalLossLimit();
      candidate.threshold=0; candidate.initial=g_initial; candidate.reserve=g_reserve;
      candidate.fees=g_profile.fees_per_lot; candidate.slippage=g_profile.slippage;
      candidate.locked_at=(long)now; candidate.trades=info.trades; candidate.losers=info.losers;
      candidate.gross_losses=info.gross_losses;
      double floor=SafetyFloor(candidate);
      if(prior_stop || info.start_balance+info.lowest_realized_pnl<=floor || equity<=floor) candidate.breached=1;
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

// Exactly four black labels. Safety diagnostics go to the Experts log,
// never to an additional chart label. No custom indicator title.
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
   int y=12+18*(bottom ? 3-row : row);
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
void DisplayRows(const string lot20,const string lot30,const string lot40,const string lot50,const string status,const string tooltip)
{
   bool has_status=(status!="");
   SetLabel(0,"M5 ("+FormatSL(SL20)+" SL): "+lot20,tooltip);
   SetLabel(1,"M5 ("+FormatSL(SL30)+" SL): "+lot30,tooltip);
   SetLabel(2,"M5 ("+FormatSL(SL40)+" SL): "+lot40,tooltip);
   SetLabel(3,"M5 ("+FormatSL(SL50)+" SL): "+lot50,tooltip);
   if(g_last_status!=status)
   {
      if(has_status) Print("FTMO Risk & Volume v1.20: ",status);
      else Print("FTMO Risk & Volume v1.20: conservative reference volumes available");
      g_last_status=status;
   }
   RedrawIfChanged();
}
void ShowUnavailable(const string why)
{
   DisplayRows("--","--","--","--","WARNING: "+why,"No verified current volume available. See Experts log.");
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
      double price_loss=dist*m.loss_per_price_unit;
      double reserve=vol*(price_loss+MathMax(price_loss*EXECUTION_ALLOWANCE,m.cost_per_lot));
      if(!ValidNumber(reserve) || reserve<0) { why="Open stop valuation failed"; return false; }
      projected-=reserve;
   }
   if(PositionsTotal()!=positions || OrdersTotal()!=orders || !ValidNumber(projected))
      { why="Open exposure changed; refreshing"; return false; }
   return true;
}
// MT5 risk and volume stay in native lots. Only chart labels use FTMO units.
string FormatDisplayVolume(const double lots,const int lot_digits)
{
   int display_digits=(int)MathMax(1,lot_digits-1);
   return DoubleToString(lots*FTMO_DISPLAY_MULTIPLIER,display_digits)+" FTMO units";
}
void ShowDynamic(const DailyPlan &p,const DayInfo &info,const double balance,const double equity,
                 const double allowance,const double lot20,const double lot30,const double lot40,const double lot50,
                 const int digits,const string status)
{
   string tooltip=StringFormat("FTMO %I64d | %s | %s | Risk Plan v2.0 (v1.20)\n"
      "Current balance: %.2f | Usable risk capital: %.2f | Reference cap: %.2f\n"
      "Midnight balance (safety only): %.2f | Personal target: %.2f | Personal loss: %.2f\n"
      "Realized today: %.2f | Realized peak: %.2f | Equity: %.2f | Safety floor: %.2f\n"
      "Risk after safety caps: %.2f | Execution allowance: 5%%\n"
      "Closed trades: %d | Counted losses: %d/%d (negative price AND net P/L)\n"
      "One position at a time. Reference SLs only. Check actual stop, margin and costs. No order blocking or closing.",
      g_profile.login,g_currency,EnumToString((FTMOPhase)p.phase),balance,
      UsableRiskCapital(balance),CurrentEntryRisk(balance),p.start_balance,
      PersonalProfitTarget(),PersonalLossLimit(),info.realized_pnl,info.highest_realized_pnl,
      equity,SafetyFloor(p),allowance,info.trades,info.losers,p.divisor);
   tooltip+="\nDisplay conversion: 10 FTMO units = 1 MT5 lot (user-defined).";
   tooltip+="\nActual MT5 volumes (lots): 20 SL: "+DoubleToString(lot20,digits)+
            " | 30 SL: "+DoubleToString(lot30,digits)+
            " | 40 SL: "+DoubleToString(lot40,digits)+
            " | 50 SL: "+DoubleToString(lot50,digits);
   if(status!="") tooltip+="\n"+status;
   DisplayRows(FormatDisplayVolume(lot20,digits),FormatDisplayVolume(lot30,digits),
               FormatDisplayVolume(lot40,digits),FormatDisplayVolume(lot50,digits),status,tooltip);
}
string HardSafetyStatus(const DailyPlan &p,const DayInfo &info,const double balance,const double equity)
{
   if(p.breached!=0 || equity<=SafetyFloor(p)) return "NO NEW ENTRY: daily safety stop reached";
   if(info.highest_realized_pnl>=PersonalProfitTarget()) return "NO NEW ENTRY: daily profit target reached";
   if(info.losers>=p.divisor) return StringFormat("NO NEW ENTRY: %d/%d counted losses",info.losers,p.divisor);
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
      { Print("FTMO Risk & Volume v1.20: ",audit); g_last_loss_report=audit; }
   string status=HardSafetyStatus(p,info,balance,equity);
   double allowance=0,lot20=0,lot30=0,lot40=0,lot50=0;
   int digits=2;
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
         // Current balance determines reference risk. Midnight-based floors
         // still cap the available risk. Never credit unrealized profit.
         double room=MathMax(0.0,MathMin(balance,projected)-SafetyFloor(p));
         allowance=MathMin(CurrentEntryRisk(balance),room);
         // Round DOWN to cents. Native lot calculation rounds DOWN again.
         allowance=MathFloor(MathMax(0.0,allowance)*100.0+1e-8)/100.0;
         digits=(int)MathMax(2,m.volume_digits);
         if(allowance<=0)
            status="NO NEW ENTRY: no remaining risk";
         else if(!CalculateFixedLots(m,allowance,lot20,lot30,lot40,lot50,why))
            { lot20=0; lot30=0; lot40=0; lot50=0; status="NO NEW ENTRY: "+why; }
         else if(lot20<=0 && lot30<=0 && lot40<=0 && lot50<=0) status="NO NEW ENTRY: below minimum feasible volume";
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
   if(status!="") { lot20=0; lot30=0; lot40=0; lot50=0; allowance=0; }
   else if(positions>0) status="REFERENCE ONLY: position open; no additional entry";
   ShowDynamic(p,info,balance,fresh_equity,allowance,lot20,lot30,lot40,lot50,digits,status);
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
   for(int i=0;i<4;i++) DeleteLabel(LabelName(i));
   if(!EventSetMillisecondTimer(100)) return INIT_FAILED;
   g_active=true;
   Print("FTMO Risk & Volume v1.20 initialized. File: ",MQLInfoString(MQL_PROGRAM_NAME));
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
   for(int i=0;i<4;i++) ObjectDelete(0,LabelName(i));
   ChartRedraw(); g_active=false;
}
//+--------------------------------------------------------------------------+
