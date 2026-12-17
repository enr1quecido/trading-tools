//+--------------------------------------------------------------------------+
//| FTMO Risk & Volume.mq5                                                   |
//| Author: Enrique Briceno                                                  |
//| Copyright (c) 2026 Enrique Briceno                                       |
//| License: MIT                                                             |
//| Native chart indicator. No trade requests or external libraries.         |
//| FTMO 2-Step USD/EUR accounts, GER40.cash, intraday.                      |
//| v1.10: allocate remaining daily budget across planned entries.           |
//| Preserves daily budget and four-loss/EUR threshold controls.             |
//| UNCOMPILED / UNTESTED IN MT5: validate on demo before relying on.        |
//+--------------------------------------------------------------------------+
#property copyright "Copyright (c) 2026 Enrique Briceno"
#property link "https://github.com/enr1quecido/trading-tools"
#property version "1.10"
#property indicator_chart_window
#property indicator_buffers 1
#property indicator_plots 1
#property indicator_type1 DRAW_NONE
#property indicator_label1 ""
#property strict
#property description "FTMO 2-Step USD/EUR risk and lot estimate for GER40.cash. No trade execution."

enum FTMOPhase { Challenge=0, Verification=1, Funded=2 };
input ENUM_BASE_CORNER InpLabelPosition = CORNER_LEFT_LOWER; // Label position
input double InpStopLoss1 = 15.0;                           // SL 1 (DAX points)
input double InpStopLoss2 = 20.0;                           // SL 2 (DAX points)
input double InpStopLoss3 = 25.0;                           // SL 3 (DAX points)
input double InpStopLoss4 = 30.0;                           // SL 4 (DAX points)
input group "Account risk profile (save once per account)"
input long InpSettingsAccountLogin = 0;                    // Save settings for account login (0 = load saved)
input double InpInitialAccountSize = 100000.0;              // Initial account size (account currency)
input double InpSafetyReservePercent = 0.50;               // Safety reserve (% of initial size)
input FTMOPhase InpPhase = Challenge;                       // FTMO phase
input int InpPlannedDailyTrades = 4;                        // Planned daily trades
input int InpMaxDailyStopLosses = 4;                       // Maximum daily Stop Losses
input double InpStopLossThresholdEUR = 100.0;              // Stop Loss threshold (EUR)
input bool InpMatchSheetVolumeRounding = true;             // Round down to 0.10 lots (sheet)
input group "Trading cost allowance (account currency)"
input double InpRoundTripCostsPerLot = 0.0;                 // Commission + fees, account currency/lot
input double InpExtraSlippagePoints = 0.0;                  // Extra adverse execution distance (DAX pts)

const string RISK_SYMBOL = "GER40.cash";
const string PREFIX = "FTMO_RV_IND_";
// Derived from the verified original funding, never the live balance.
double g_initial=0.0, g_equity_floor=0.0, g_daily_limit=0.0, g_reserve=0.0;
string g_currency="";
const int PROFILE_MAGIC=26012108;
struct AccountProfile
{
   int magic;
   long login;
   int currency_code; // 1 USD, 2 EUR
   double initial;
   double reserve_pct;
   int phase;
   int planned;
   int max_losses;
   double threshold_eur;
   double fees_per_lot;
   double slippage;
};
AccountProfile g_profile;
bool g_profile_saved=false;
string g_profile_identity="";
string g_profile_report="";
const int STATE_MAGIC = 26012101;
const double MONEY_TOL = 0.011;

struct DayTrade
{
   ulong position_id;
   ulong entry_order;
   datetime closed_at;
   double entered;
   double exited;
   double net;
};
struct DayInfo
{
   double start_balance;
   double gross_losses;
   double observed_cost_per_lot;
   int trades;
   int losers;
};
struct DailyState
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

string g_last_status = "";
string g_last_loss_report = "";
string g_eur_usd_symbol = "";
bool g_eur_usd_inverse = false;
const int SL_ROWS = 4;
double g_sl[4];
double g_hidden[]; // Invisible buffer; only chart labels are displayed.
bool g_dirty=false;
bool g_active=false;

// Exact sheet B17 model, scaled by the original account size. Whole account-currency units.
double ModelBudget(const double balance, const FTMOPhase phase)
{
   double total_room = MathMax(0.0, balance-g_equity_floor);
   double usable = MathMax(0.0, total_room-g_reserve);
   double cap = MathMin(g_daily_limit-g_reserve, usable);
   if(phase == Funded)
      return MathFloor(MathMax(0.0, MathMin(cap, MathMin(0.10*total_room, 0.01*g_initial))));
   double target = NormalizeDouble(g_initial*(phase == Challenge ? 1.10 : 1.05),2);
   if(balance >= target) return 0.0;
   cap = MathMin(cap, g_initial*(phase == Challenge ? 0.02 : 0.015));
   cap = MathMin(cap, (0.02*g_initial/(0.10*g_initial-g_reserve))*usable);
   cap = MathMin(cap, MathMax(0.0015*g_initial, 1.5*(target-balance)));
   return MathFloor(MathMax(0.0, cap));
}

bool ValidNumber(const double n) { return MathIsValidNumber(n); }

// UTC calendar helpers. FTMO MT5 uses US DST (GMT+2/GMT+3),
// while FTMO loss-limit reset follows Prague/Berlin (EU DST).
datetime DateAt(const int year,const int month,const int day,const int hour)
{
   MqlDateTime d; ZeroMemory(d);
   d.year=year; d.mon=month; d.day=day; d.hour=hour;
   return StructToTime(d);
}
datetime FirstSunday(const int year,const int month,const int hour)
{
   datetime d=DateAt(year,month,1,hour);
   MqlDateTime s; TimeToStruct(d,s);
   return d+(datetime)((7-s.day_of_week)%7)*86400;
}
datetime LastSunday(const int year,const int month,const int hour)
{
   // Only March and October (both 31 days) are used here.
   datetime d=DateAt(year,month,31,hour);
   MqlDateTime s; TimeToStruct(d,s);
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
   datetime start=FirstSunday(d.year,3,7)+7*86400;
   datetime end=FirstSunday(d.year,11,6);
   return (utc>=start && utc<end) ? 10800 : 7200;
}
bool GetTradingDay(datetime &server_now,datetime &server_start,int &day,string &why)
{
   if(MQLInfoInteger(MQL_TESTER)) { why="Live/demo terminal required"; return false; }
   if(!TerminalInfoInteger(TERMINAL_CONNECTED)) { why="Disconnected"; return false; }
   datetime utc=TimeGMT();
   server_now=TimeTradeServer();
   if(utc<=0 || server_now<=0 || TimeCurrent()<=0)
      { why="Clock unavailable"; return false; }
   if(MathAbs((double)(server_now-utc-ServerOffset(utc)))>90.0 ||
      MathAbs((double)(server_now-TimeCurrent()))>60.0)
      { why="Check FTMO server / Windows clock"; return false; }
   MqlDateTime local;
   if(!TimeToStruct(utc+PragueOffset(utc),local))
      { why="Clock conversion failed"; return false; }
   if(local.day_of_week==0 || local.day_of_week==6)
      { why="Weekend"; return false; }
   day=local.year*10000+local.mon*100+local.day;
   datetime local_midnight=DateAt(local.year,local.mon,local.day,0);
   // Weekday midnight cannot coincide with the Sunday DST transitions.
   datetime utc_midnight=local_midnight-PragueOffset(utc);
   server_start=utc_midnight+ServerOffset(utc_midnight);
   if(server_start>server_now) { why="Invalid daily reset"; return false; }
   return true;
}

bool ReadDealMoney(const ulong ticket,double &net,double &cost)
{
   double p,c,s,f;
   if(!HistoryDealGetDouble(ticket,DEAL_PROFIT,p) ||
      !HistoryDealGetDouble(ticket,DEAL_COMMISSION,c) ||
      !HistoryDealGetDouble(ticket,DEAL_SWAP,s) ||
      !HistoryDealGetDouble(ticket,DEAL_FEE,f)) return false;
   net=p+c+s+f;
   cost=MathMax(0.0,-c)+MathMax(0.0,-f);
   return ValidNumber(net) && ValidNumber(cost);
}

// Convert the USD net loss at the position close using the broker's
// EUR/USD (or USD/EUR) M1 opening quote for that minute. This is a
// stable historical FX estimate, not the current exchange rate.
// A missing historical quote must not silently undercount Stop Losses.
bool HistoricalLossEUR(const double account_loss,const datetime closed_at,double &eur_loss)
{
   if(g_currency=="EUR") { eur_loss=NormalizeDouble(account_loss,2); return ValidNumber(eur_loss) && eur_loss>=0; }
   if(g_currency!="USD") return false;
   if(g_eur_usd_symbol=="")
   {
      for(int pass=0;pass<2 && g_eur_usd_symbol=="";pass++)
      {
         bool selected=(pass==0);
         int count=SymbolsTotal(selected);
         for(int i=0;i<count;i++)
         {
            string sym=SymbolName(i,selected);
            string base=SymbolInfoString(sym,SYMBOL_CURRENCY_BASE);
            string quote=SymbolInfoString(sym,SYMBOL_CURRENCY_PROFIT);
            bool direct=(base=="EUR" && quote=="USD");
            bool inverse=(base=="USD" && quote=="EUR");
            if(!direct && !inverse) continue;
            long mode;
            if(!SymbolInfoInteger(sym,SYMBOL_TRADE_CALC_MODE,mode) ||
               (mode!=SYMBOL_CALC_MODE_FOREX && mode!=SYMBOL_CALC_MODE_FOREX_NO_LEVERAGE))
               continue;
            if(!SymbolSelect(sym,true)) continue;
            g_eur_usd_symbol=sym;
            g_eur_usd_inverse=inverse;
            break;
         }
      }
   }
   if(g_eur_usd_symbol=="" || closed_at<=0) return false;
   datetime minute=(datetime)(((long)closed_at/60)*60);
   MqlRates rates[1];
   if(CopyRates(g_eur_usd_symbol,PERIOD_M1,minute,1,rates)!=1 ||
      rates[0].time!=minute || !ValidNumber(rates[0].open) || rates[0].open<=0)
      return false;
   eur_loss=NormalizeDouble(g_eur_usd_inverse ? account_loss*rates[0].open : account_loss/rates[0].open,2);
   return ValidNumber(eur_loss) && eur_loss>=0;
}

// Account-wide reconciliation. Only complete intraday positions are
// supported. Overnight closures, reversals, multiple entries in one
// position, and non-trading cash changes today deliberately fail closed.
bool ReadDayHistory(const datetime from,const datetime now,const double balance,
                    DayInfo &info,string &why,string &loss_report)
{
   ZeroMemory(info);
   loss_report="";
   if(!HistorySelect(0,now+60)) { why="History unavailable"; return false; }
   int n=HistoryDealsTotal();
   if(n<1) { why="Funding history missing"; return false; }
   DayTrade trades[];
   double all_cash=0.0, today_cash=0.0;
   bool funding_found=false;
   for(int i=0;i<n;i++)
   {
      ulong t=HistoryDealGetTicket(i);
      long type, when;
      double net,cost;
      if(t==0 || !HistoryDealGetInteger(t,DEAL_TYPE,type) ||
         !HistoryDealGetInteger(t,DEAL_TIME,when) || !ReadDealMoney(t,net,cost) ||
         when<=0 || when>now+5)
         { why="Incomplete deal history"; return false; }
      if(i==0)
      {
         if(type!=DEAL_TYPE_BALANCE || MathAbs(net-g_initial)>MONEY_TOL)
            { why="Initial funding / profile mismatch"; return false; }
         funding_found=true;
         all_cash+=net;
         // On the first trading day FTMO uses initial capital, not zero.
         continue;
      }
      if(type==DEAL_TYPE_CREDIT)
         { why="Credit operations unsupported"; return false; }
      all_cash+=net;
      bool market=(type==DEAL_TYPE_BUY || type==DEAL_TYPE_SELL);
      if(market)
      {
         double vol;
         if(!HistoryDealGetDouble(t,DEAL_VOLUME,vol) || !ValidNumber(vol) || vol<=0)
            { why="Invalid historical volume"; return false; }
         if(HistoryDealGetString(t,DEAL_SYMBOL)==RISK_SYMBOL)
            info.observed_cost_per_lot=MathMax(info.observed_cost_per_lot,2.0*cost/vol);
      }
      if(when<from) continue;
      today_cash+=net;
      if(!market) { why="Cash adjustment / separate fee today"; return false; }
      long id,entry,order;
      double volume;
      if(!HistoryDealGetInteger(t,DEAL_POSITION_ID,id) || id<=0 ||
         !HistoryDealGetInteger(t,DEAL_ENTRY,entry) ||
         !HistoryDealGetInteger(t,DEAL_ORDER,order) || order<=0 ||
         !HistoryDealGetDouble(t,DEAL_VOLUME,volume))
         { why="Position history incomplete"; return false; }
      int j=-1;
      for(int k=0;k<ArraySize(trades);k++)
         if(trades[k].position_id==(ulong)id) { j=k; break; }
      if(j<0)
      {
         if(entry!=DEAL_ENTRY_IN) { why="Overnight or missing entry"; return false; }
         j=ArraySize(trades);
         if(ArrayResize(trades,j+1)!=j+1) { why="History memory error"; return false; }
         ZeroMemory(trades[j]);
         trades[j].position_id=(ulong)id;
         trades[j].entry_order=(ulong)order;
      }
      if(entry==DEAL_ENTRY_IN)
      {
         if(trades[j].entry_order!=(ulong)order || trades[j].exited>0.0)
            { why="Multiple entries / scale-in"; return false; }
         trades[j].entered+=volume;
      }
      else if(entry==DEAL_ENTRY_OUT || entry==DEAL_ENTRY_OUT_BY)
      {
         trades[j].exited+=volume;
         if(when>(long)trades[j].closed_at) trades[j].closed_at=(datetime)when;
         if(trades[j].exited>trades[j].entered+1e-7)
            { why="Exit volume mismatch"; return false; }
      }
      else { why="Reversal unsupported"; return false; }
      trades[j].net+=net;
   }
   if(!funding_found || !ValidNumber(all_cash) || MathAbs(all_cash-balance)>MONEY_TOL)
      { why="History / balance mismatch"; return false; }
   info.start_balance=NormalizeDouble(balance-today_cash,2);
   if(!ValidNumber(info.start_balance) || info.start_balance<=0.0)
      { why="Midnight balance unavailable"; return false; }
   for(int j=0;j<ArraySize(trades);j++)
   {
      if(trades[j].entered<=0 || MathAbs(trades[j].entered-trades[j].exited)>1e-7)
         { why="Position not fully reconciled"; return false; }
      info.trades++;
      // Every negative net result consumes the monetary risk budget.
      // Only a loss strictly above the EUR threshold counts as an SL.
      double pnl=NormalizeDouble(trades[j].net,2);
      if(pnl<0.0)
      {
         info.gross_losses-=pnl;
         double eur_loss;
         if(!HistoricalLossEUR(-pnl,trades[j].closed_at,eur_loss))
            { why="EUR/USD history unavailable"; return false; }
         bool is_sl=(eur_loss>g_profile.threshold_eur);
         if(is_sl) info.losers++;
         loss_report+=StringFormat("\nPosition %I64u | closed %s | net %s %.2f | loss EUR %.2f | %s",
                                   trades[j].position_id,
                                   TimeToString(trades[j].closed_at,TIME_DATE|TIME_SECONDS),
                                   g_currency,pnl,eur_loss,(is_sl ? "SL" : "Below/equal threshold"));
      }
   }
   info.gross_losses=NormalizeDouble(info.gross_losses,2);
   return true;
}

// Separate immutable daily plan per account/server/date. Common folder
// persists across restarts/timeframes and shares state across terminals
// on this PC. No share flags: file opens exclusively while updating.
string AccountKey()
{
   string server=AccountInfoString(ACCOUNT_SERVER);
   uint hash=2166136261;
   for(int i=0;i<StringLen(server);i++)
      hash=(uint)((hash^(uint)StringGetCharacter(server,i))*16777619);
   return "FTMO_RV_"+IntegerToString(AccountInfoInteger(ACCOUNT_LOGIN))+"_"+
          StringFormat("%08X",hash);
}
string StateFile(const int day)
{
   return AccountKey()+"_"+IntegerToString(day)+".bin";
}
string ProfileFile()
{
   return AccountKey()+"_profile.bin";
}
int CurrencyCode()
{
   if(g_currency=="USD") return 1;
   if(g_currency=="EUR") return 2;
   return 0;
}
bool ValidProfile(const AccountProfile &p)
{
   return p.magic==PROFILE_MAGIC && p.login==AccountInfoInteger(ACCOUNT_LOGIN) &&
          p.currency_code==CurrencyCode() && p.currency_code>0 &&
          ValidNumber(p.initial) && p.initial>=100 &&
          ValidNumber(p.reserve_pct) && p.reserve_pct>=0 && p.reserve_pct<5 &&
          p.phase>=0 && p.phase<=2 && p.planned>=1 && p.max_losses>=1 &&
          ValidNumber(p.threshold_eur) && p.threshold_eur>=0 &&
          ValidNumber(p.fees_per_lot) && p.fees_per_lot>=0 &&
          ValidNumber(p.slippage) && p.slippage>=0;
}
void InputProfile(AccountProfile &p)
{
   ZeroMemory(p);
   p.magic=PROFILE_MAGIC; p.login=AccountInfoInteger(ACCOUNT_LOGIN);
   p.currency_code=CurrencyCode(); p.initial=InpInitialAccountSize;
   p.reserve_pct=InpSafetyReservePercent; p.phase=(int)InpPhase;
   p.planned=InpPlannedDailyTrades; p.max_losses=InpMaxDailyStopLosses;
   p.threshold_eur=InpStopLossThresholdEUR; p.fees_per_lot=InpRoundTripCostsPerLot;
   p.slippage=InpExtraSlippagePoints;
}
bool ReadProfile(AccountProfile &p,string &why)
{
   int h=FileOpen(ProfileFile(),FILE_READ|FILE_BIN|FILE_COMMON);
   if(h==INVALID_HANDLE) { why="Account settings unavailable"; return false; }
   bool ok=(FileSize(h)==sizeof(p) && FileReadStruct(h,p)==sizeof(p) && ValidProfile(p));
   FileClose(h);
   if(!ok) why="Account profile invalid";
   return ok;
}
bool SameProfile(const AccountProfile &a,const AccountProfile &b)
{
   return a.initial==b.initial && a.reserve_pct==b.reserve_pct && a.phase==b.phase &&
          a.planned==b.planned && a.max_losses==b.max_losses &&
          a.threshold_eur==b.threshold_eur && a.fees_per_lot==b.fees_per_lot &&
          a.slippage==b.slippage;
}
// Explicit login gates profile writes. A chart carrying inputs for a
// different account can only load the active account's saved profile.
bool ResolveProfile(const int day,bool &save_needed,string &why)
{
   string identity=AccountKey();
   if(identity!=g_profile_identity)
   {
      g_profile_identity=identity; g_profile_saved=false;
      g_eur_usd_symbol=""; g_eur_usd_inverse=false;
      g_last_loss_report=""; g_profile_report="";
   }
   save_needed=false;
   bool exists=FileIsExist(ProfileFile(),FILE_COMMON);
   AccountProfile saved;
   if(exists && !ReadProfile(saved,why)) return false;
   bool apply=(InpSettingsAccountLogin==AccountInfoInteger(ACCOUNT_LOGIN) && !g_profile_saved);
   if(apply)
   {
      InputProfile(g_profile);
      if(!ValidProfile(g_profile)) { why="Invalid account risk inputs"; return false; }
      if(exists && !SameProfile(saved,g_profile) && FileIsExist(StateFile(day),FILE_COMMON))
      {
         // Preserve the locked morning settings. Do not silently loosen
         // or reset the daily plan when a profile is edited intraday.
         why="Profile locked today; load saved settings"; return false;
      }
      save_needed=(!exists || !SameProfile(saved,g_profile));
      if(!save_needed) g_profile_saved=true;
   }
   else if(exists) g_profile=saved;
   else
   {
      why="Set save login to "+IntegerToString(AccountInfoInteger(ACCOUNT_LOGIN));
      return false;
   }
   g_initial=g_profile.initial;
   g_equity_floor=NormalizeDouble(0.90*g_initial,2);
   g_daily_limit=NormalizeDouble(0.05*g_initial,2);
   g_reserve=NormalizeDouble(g_initial*g_profile.reserve_pct/100.0,2);
   if(g_reserve>=g_daily_limit) { why="Reserve exceeds daily limit"; return false; }
   return true;
}
bool SaveProfile(string &why)
{
   if(AccountKey()!=g_profile_identity || !ValidProfile(g_profile))
      { why="Account changed; refreshing"; return false; }
   int h=FileOpen(ProfileFile(),FILE_READ|FILE_WRITE|FILE_BIN|FILE_COMMON);
   if(h==INVALID_HANDLE) { why="Account profile write unavailable"; return false; }
   bool ok=FileSeek(h,0,SEEK_SET) && FileWriteStruct(h,g_profile)==sizeof(g_profile);
   FileFlush(h);
   ok=ok && FileSize(h)==sizeof(g_profile);
   FileClose(h);
   if(!ok) { why="Account profile write failed"; return false; }
   g_profile_saved=true;
   return true;
}
bool WriteState(const int handle,DailyState &state)
{
   if(!FileSeek(handle,0,SEEK_SET)) return false;
   if(FileWriteStruct(handle,state)!=sizeof(state)) return false;
   FileFlush(handle);
   return FileSize(handle)==sizeof(state);
}
bool LoadDailyPlan(const int day,const DayInfo &info,DailyState &state,string &why)
{
   string path=StateFile(day);
   bool exists=FileIsExist(path,FILE_COMMON);
   int h=FileOpen(path,FILE_READ|FILE_WRITE|FILE_BIN|FILE_COMMON);
   if(h==INVALID_HANDLE) { why="Daily state unavailable"; return false; }
   bool ok=false, changed=false;
   if(FileSize(h)==0 && !exists)
   {
      // ReadDayHistory has already reconciled all cash movements with
      // the live balance and verified today's fully closed positions.
      // For a first installation mid-session, reconstruct the budget
      // from midnight balance, never from the current balance. Lock
      // the selected phase and planned count as the original day plan.
      ZeroMemory(state);
      state.magic=STATE_MAGIC; state.day=day;
      state.phase=g_profile.phase; state.planned=g_profile.planned;
      state.start_balance=info.start_balance;
      state.budget=ModelBudget(info.start_balance,(FTMOPhase)g_profile.phase);
      // Preserve ALL already incurred losses and completed trades.
      state.gross_losses=info.gross_losses;
      state.trades=info.trades;
      state.losers=info.losers;
      changed=true; ok=true;
   }
   else if(FileSize(h)==sizeof(state) &&
           FileReadStruct(h,state)==sizeof(state))
   {
      if(state.magic!=STATE_MAGIC || state.day!=day || state.planned<1 ||
         state.phase<0 || state.phase>2 || !ValidNumber(state.start_balance) ||
         !ValidNumber(state.budget) || !ValidNumber(state.gross_losses) ||
         state.trades<0 || state.losers<0 || state.losers>state.trades ||
         state.gross_losses<0 || state.budget<0 ||
         MathAbs(state.start_balance-info.start_balance)>MONEY_TOL ||
         MathAbs(state.budget-ModelBudget(state.start_balance,(FTMOPhase)state.phase))>MONEY_TOL)
         why="Daily state / history mismatch";
      else if(state.phase!=g_profile.phase || state.planned!=g_profile.planned)
         why="Phase / trade plan locked today";
      // Reclassify losses from verified history using the current EUR threshold.
      // Older versions stored every negative trade as a loss; that count
      // may legitimately decrease. Never reset the monetary budget.
      else if(info.trades<state.trades ||
              info.gross_losses+MONEY_TOL<state.gross_losses)
         why="History changed / recorded losses decreased";
      else
      {
         changed=(info.trades!=state.trades || info.losers!=state.losers ||
                  info.gross_losses>state.gross_losses);
         state.trades=info.trades; state.losers=info.losers;
         state.gross_losses=MathMax(state.gross_losses,info.gross_losses);
         ok=true;
      }
   }
   else why="Daily state corrupt";
   if(ok && changed && !WriteState(h,state)) { why="Daily state write failed"; ok=false; }
   FileClose(h);
   return ok;
}

// Volume sizing is direction-neutral: evaluate both buys and sells,
// using the entry-to-stop distance and an adverse slippage allowance.
struct RiskMarket
{
   double bid,ask,tick_size,point,min_volume,max_volume,step;
   double margin_free,cost_per_lot,stop_distance;
   double loss_per_price_unit,margin_per_lot;
   int volume_digits;
};
int VolumeDigits(const double step)
{
   for(int d=0;d<=8;d++)
      if(MathAbs(step-NormalizeDouble(step,d))<1e-10) return d;
   return 8;
}
// Conservative direct FX conversion of a positive cost to the account currency.
// First use Market Watch (including hidden conversion symbols), then the
// full symbol list. No assumed exchange rate or hardcoded tick value.
bool CostConversion(const string currency,const datetime now,double &rate)
{
   rate=0.0;
   if(currency==g_currency) { rate=1.0; return true; }
   if(currency=="") return false;
   for(int pass=0;pass<2;pass++)
   {
      bool selected=(pass==0);
      int count=SymbolsTotal(selected);
      for(int i=0;i<count;i++)
      {
         string symbol=SymbolName(i,selected);
         if(symbol=="") continue;
         string base=SymbolInfoString(symbol,SYMBOL_CURRENCY_BASE);
         string quote=SymbolInfoString(symbol,SYMBOL_CURRENCY_PROFIT);
         bool direct=(base==currency && quote==g_currency);
         bool inverse=(base==g_currency && quote==currency);
         if(!direct && !inverse) continue;
         long mode;
         if(!SymbolInfoInteger(symbol,SYMBOL_TRADE_CALC_MODE,mode) ||
            (mode!=SYMBOL_CALC_MODE_FOREX && mode!=SYMBOL_CALC_MODE_FOREX_NO_LEVERAGE))
            continue;
         if(!selected && !SymbolSelect(symbol,true)) continue;
         MqlTick tick;
         if(!SymbolInfoTick(symbol,tick) || !ValidNumber(tick.bid) ||
            !ValidNumber(tick.ask) || tick.bid<=0 || tick.ask<tick.bid ||
            tick.time<=0 || now-tick.time>60 || tick.time-now>5) continue;
         rate=MathMax(rate,direct ? tick.ask : 1.0/tick.bid);
      }
      if(rate>0 && ValidNumber(rate)) return true;
   }
   return false;
}

// Native indicator-compatible CFD calculations. MetaQuotes documents
// separate margin formulas for CFD, CFDLEVERAGE and CFDINDEX.
// Unsupported calculation modes or missing specifications fail closed.
// References:
// https://www.mql5.com/en/book/automation/symbols/symbols_margin
// https://www.mql5.com/en/book/automation/experts/experts_ordercalcprofit
bool ReadContractRisk(const datetime now,RiskMarket &m,string &why)
{
   long mode,leverage=AccountInfoInteger(ACCOUNT_LEVERAGE);
   double contract,initial,maintenance,tick_loss,tick_profit;
   if(!SymbolInfoInteger(RISK_SYMBOL,SYMBOL_TRADE_CALC_MODE,mode) ||
      (mode!=SYMBOL_CALC_MODE_CFD && mode!=SYMBOL_CALC_MODE_CFDLEVERAGE &&
       mode!=SYMBOL_CALC_MODE_CFDINDEX))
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
   // CFD P/L = price distance * contract size * volume, then convert.
   // Also cross-check broker tick values; use the larger estimate.
   double contract_loss=contract*profit_fx;
   double reported_loss=MathMax(tick_loss,tick_profit)/m.tick_size;
   m.loss_per_price_unit=MathMax(contract_loss,reported_loss);
   // Check both initial and maintenance rates for both directions.
   double bi,bm,si,sm;
   if(!SymbolInfoMarginRate(RISK_SYMBOL,ORDER_TYPE_BUY,bi,bm) ||
      !SymbolInfoMarginRate(RISK_SYMBOL,ORDER_TYPE_SELL,si,sm) ||
      !ValidNumber(bi) || !ValidNumber(bm) || !ValidNumber(si) || !ValidNumber(sm) ||
      bi<=0 || si<=0 || bm<0 || sm<0)
      { why="Margin rates unavailable"; return false; }
   double rate=MathMax(MathMax(bi,si),MathMax(bm,sm));
   // Use the higher current quote. For CFDINDEX the documented tick-price
   // factor is included. Broker tick values may already be converted;
   // retaining the larger converted estimate intentionally errs high.
   double base=contract*m.ask;
   if(mode==SYMBOL_CALC_MODE_CFDLEVERAGE)
   {
      if(leverage<=0) { why="Account leverage unavailable"; return false; }
      base/=(double)leverage;
   }
   else if(mode==SYMBOL_CALC_MODE_CFDINDEX)
      base*=MathMax(contract,reported_loss);
   // A nonzero fixed initial margin overrides the price formula.
   // Preserve the larger requirement if maintenance is higher.
   if(initial>0) base=MathMax(initial,maintenance);
   else base=MathMax(base,maintenance);
   m.margin_per_lot=base*rate*margin_fx;
   // A 5% margin cushion covers modest price/conversion changes; dynamic
   // broker margin tiers cannot be guaranteed by an indicator.
   m.margin_per_lot*=1.05;
   if(!ValidNumber(m.loss_per_price_unit) || m.loss_per_price_unit<=0 ||
      !ValidNumber(m.margin_per_lot) || m.margin_per_lot<=0)
      { why="Invalid loss / margin estimate"; return false; }
   return true;
}

bool ReadMarket(const datetime now,const double observed_cost,RiskMarket &m,string &why)
{
   MqlTick tick;
   if(!SymbolInfoTick(RISK_SYMBOL,tick) || !ValidNumber(tick.bid) || !ValidNumber(tick.ask) || tick.bid<=0 || tick.ask<tick.bid ||
      tick.time<=0 || now-tick.time>15 || tick.time-now>5)
      { why="No fresh DAX quote"; return false; }
   long mode,orders,stops;
   if(!SymbolInfoInteger(RISK_SYMBOL,SYMBOL_TRADE_MODE,mode) || mode!=SYMBOL_TRADE_MODE_FULL ||
      !SymbolInfoInteger(RISK_SYMBOL,SYMBOL_ORDER_MODE,orders) ||
      (orders & SYMBOL_ORDER_MARKET)==0 || (orders & SYMBOL_ORDER_SL)==0 ||
      !SymbolInfoInteger(RISK_SYMBOL,SYMBOL_TRADE_STOPS_LEVEL,stops) || stops<0)
      { why="DAX trade / stop unavailable"; return false; }
   double limit;
   if(!SymbolInfoDouble(RISK_SYMBOL,SYMBOL_TRADE_TICK_SIZE,m.tick_size) ||
      !SymbolInfoDouble(RISK_SYMBOL,SYMBOL_POINT,m.point) ||
      !SymbolInfoDouble(RISK_SYMBOL,SYMBOL_VOLUME_MIN,m.min_volume) ||
      !SymbolInfoDouble(RISK_SYMBOL,SYMBOL_VOLUME_MAX,m.max_volume) ||
      !SymbolInfoDouble(RISK_SYMBOL,SYMBOL_VOLUME_STEP,m.step) ||
      !SymbolInfoDouble(RISK_SYMBOL,SYMBOL_VOLUME_LIMIT,limit))
      { why="Contract specifications unavailable"; return false; }
   if(m.tick_size<=0 || m.point<=0 || m.min_volume<=0 || m.max_volume<m.min_volume ||
      m.step<=0 || limit<0 || !ValidNumber(m.tick_size) || !ValidNumber(m.point) || !ValidNumber(m.step) ||
      !ValidNumber(m.min_volume) || !ValidNumber(m.max_volume) || !ValidNumber(limit))
      { why="Invalid contract specifications"; return false; }
   if(limit>0) m.max_volume=MathMin(m.max_volume,limit);
   if(MathAbs(m.min_volume/m.step-MathRound(m.min_volume/m.step))>1e-7 ||
      m.max_volume/m.step>1e9)
      { why="Unsupported broker volume grid"; return false; }
   m.bid=tick.bid; m.ask=tick.ask;
   m.stop_distance=(double)stops*m.point;
   m.margin_free=AccountInfoDouble(ACCOUNT_MARGIN_FREE);
   m.cost_per_lot=MathMax(g_profile.fees_per_lot,observed_cost);
   m.volume_digits=(int)MathMax(2,VolumeDigits(m.step));
   return ValidNumber(m.margin_free) && ValidNumber(m.cost_per_lot) &&
          ReadContractRisk(now,m,why);
}

// Return -1 on failed broker calculation, 0 if over budget, 1 if feasible.
int Fits(const RiskMarket &m,const double sl,const double volume,const double allowance)
{
   // SL means the distance from the executable entry price, as in
   // Nueva Calculadora. Do not add the spread a second time.
   double buy_stop=MathFloor((m.ask-sl)/m.tick_size+1e-8)*m.tick_size;
   double sell_stop=MathCeil((m.bid+sl)/m.tick_size-1e-8)*m.tick_size;
   if(buy_stop<=0 || sell_stop<=m.bid) return -1;
   // A buy stop triggers at Bid and a sell stop at Ask. Validate both
   // actual stop levels against the current opposite quote.
   if(buy_stop>=m.bid || sell_stop<=m.ask ||
      m.bid-buy_stop+1e-8<m.stop_distance ||
      sell_stop-m.ask+1e-8<m.stop_distance) return 0;
   // Keep the separately configured slippage reserve and fee allowance.
   double buy_exit=MathFloor((buy_stop-g_profile.slippage)/m.tick_size+1e-8)*m.tick_size;
   double sell_exit=MathCeil((sell_stop+g_profile.slippage)/m.tick_size-1e-8)*m.tick_size;
   if(buy_exit<=0 || !ValidNumber(buy_exit) || !ValidNumber(sell_exit)) return -1;
   double buy_loss=(m.ask-buy_exit)*m.loss_per_price_unit;
   double sell_loss=(sell_exit-m.bid)*m.loss_per_price_unit;
   double risk=volume*(MathMax(buy_loss,sell_loss)+m.cost_per_lot);
   double margin=volume*m.margin_per_lot;
   if(!ValidNumber(risk) || !ValidNumber(margin) || risk<=0 || margin<=0)
      return -1;
   // Require enough free margin for the order AND its estimated loss.
   return (risk<=allowance && margin+risk<=m.margin_free) ? 1 : 0;
}

bool MaxVolume(const RiskMarket &m,const double sl,const double allowance,double &volume)
{
   volume=0.0;
   if(sl<m.stop_distance || m.max_volume<m.min_volume || allowance<=0 || m.margin_free<=0)
      return true;
   long lo=(long)MathRound(m.min_volume/m.step);
   long hi=(long)MathFloor(m.max_volume/m.step+1e-9);
   long best=0;
   while(lo<=hi)
   {
      long mid=lo+(hi-lo)/2;
      double v=NormalizeDouble((double)mid*m.step,m.volume_digits);
      if(v>m.max_volume+1e-10) { hi=mid-1; continue; }
      int result=Fits(m,sl,v,allowance);
      if(result<0) return false;
      if(result==1) { best=mid; lo=mid+1; }
      else hi=mid-1;
   }
   if(best>0)
   {
      volume=NormalizeDouble((double)best*m.step,m.volume_digits);
      // Match the sheet's downward 0.10-lot rounding where the broker
      // permits finer steps. Always round down again to the broker grid.
      if(InpMatchSheetVolumeRounding && m.step<0.10-1e-10)
      {
         double sheet_cap=MathFloor(volume*10.0+1e-8)/10.0;
         long capped=(long)MathFloor(sheet_cap/m.step+1e-8);
         if(capped<(long)MathRound(m.min_volume/m.step))
            { volume=0.0; return true; }
         volume=NormalizeDouble((double)MathMin(best,capped)*m.step,m.volume_digits);
         if(volume<m.min_volume-1e-10) { volume=0.0; return true; }
      }
      // Recheck exact rounded candidate. Never round up to min lot.
      int final_check=Fits(m,sl,volume,allowance);
      if(final_check<0) return false;
      if(final_check==0 || volume<m.min_volume-1e-10) volume=0;
   }
   return true;
}

// Four chart labels only, no panel or custom indicator name label.
string LabelName(const int row) { return PREFIX+"SL_"+IntegerToString(row+1); }
string SLPrefix(const int row)
{
   string s=DoubleToString(g_sl[row],2);
   while(StringLen(s)>0 && StringSubstr(s,StringLen(s)-1)=="0")
      s=StringSubstr(s,0,StringLen(s)-1);
   if(StringLen(s)>0 && StringSubstr(s,StringLen(s)-1)==".")
      s=StringSubstr(s,0,StringLen(s)-1);
   return "SL "+s+" pts: ";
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
      ObjectSetInteger(0,name,OBJPROP_YDISTANCE,12+18*(bottom ? SL_ROWS-1-row : row));
      ObjectSetInteger(0,name,OBJPROP_FONTSIZE,10);
      ObjectSetString(0,name,OBJPROP_FONT,"Arial");
      ObjectSetInteger(0,name,OBJPROP_SELECTABLE,false);
      ObjectSetInteger(0,name,OBJPROP_SELECTED,false);
      ObjectSetInteger(0,name,OBJPROP_HIDDEN,true);
      ObjectSetInteger(0,name,OBJPROP_BACK,false);
   }
   long foreground=ChartGetInteger(0,CHART_COLOR_FOREGROUND);
   if(ObjectGetInteger(0,name,OBJPROP_COLOR)!=foreground)
      { ObjectSetInteger(0,name,OBJPROP_COLOR,foreground); g_dirty=true; }
   if(ObjectGetString(0,name,OBJPROP_TEXT)!=text)
      { ObjectSetString(0,name,OBJPROP_TEXT,text); g_dirty=true; }
   if(ObjectGetString(0,name,OBJPROP_TOOLTIP)!=tooltip)
      { ObjectSetString(0,name,OBJPROP_TOOLTIP,tooltip); g_dirty=true; }
}
void RedrawIfChanged()
{
   if(g_dirty) { ChartRedraw(); g_dirty=false; }
}
void ShowStatus(const string why,const bool warning,const string details="")
{
   string status=(warning ? "WARNING" : "NO TRADE");
   for(int i=0;i<SL_ROWS;i++)
      SetLabel(i,SLPrefix(i)+status+(i==0 ? " - "+why : ""),why+details);
   if(g_last_status!=status+why)
   {
      Print("FTMO Risk & Volume: ",status," - ",why);
      g_last_status=status+why;
   }
   RedrawIfChanged();
}

void UpdateDisplay()
{
   string why="";
   if(_Symbol!=RISK_SYMBOL) { ShowStatus("Use GER40.cash chart",true); return; }
   string server_name=AccountInfoString(ACCOUNT_SERVER);
   StringToUpper(server_name);
   if(StringFind(server_name,"FTMO")<0)
      { ShowStatus("FTMO server required",true); return; }
   g_currency=AccountInfoString(ACCOUNT_CURRENCY);
   if((g_currency!="USD" && g_currency!="EUR") || AccountInfoInteger(ACCOUNT_LOGIN)<=0 ||
      MathAbs(AccountInfoDouble(ACCOUNT_CREDIT))>MONEY_TOL)
      { ShowStatus("USD/EUR FTMO account required; no credit",true); return; }
   datetime now,start; int day;
   if(!GetTradingDay(now,start,day,why)) { ShowStatus(why,true); return; }
   bool save_profile=false;
   if(!ResolveProfile(day,save_profile,why)) { ShowStatus(why,true); return; }
   // Sheet requires one open position at a time; block all pending orders too.
   if(PositionsTotal()>0 || OrdersTotal()>0)
      { ShowStatus("Position / pending order exists",false); return; }
   double balance=AccountInfoDouble(ACCOUNT_BALANCE);
   double equity=AccountInfoDouble(ACCOUNT_EQUITY);
   if(!ValidNumber(balance) || !ValidNumber(equity) || balance<=0 ||
      MathAbs(balance-equity)>MONEY_TOL)
      { ShowStatus("Account equity not reconciled",true); return; }
   DayInfo info;
   string loss_report;
   if(!ReadDayHistory(start,now,balance,info,why,loss_report)) { ShowStatus(why,true); return; }
   if(AccountKey()!=g_profile_identity || AccountInfoString(ACCOUNT_CURRENCY)!=g_currency ||
      PositionsTotal()>0 || OrdersTotal()>0 ||
      MathAbs(AccountInfoDouble(ACCOUNT_BALANCE)-balance)>MONEY_TOL)
      { ShowStatus("Account changed; refreshing",true); return; }
   DailyState plan;
   if(!LoadDailyPlan(day,info,plan,why)) { ShowStatus(why,true); return; }
   if(save_profile && !SaveProfile(why)) { ShowStatus(why,true); return; }
   string profile_report=StringFormat("Account %I64d | %s %.2f initial | %s | planned %d | max SLs %d | EUR threshold %.2f | reserve %.2f%%",
      g_profile.login,g_currency,g_initial,EnumToString((FTMOPhase)g_profile.phase),g_profile.planned,
      g_profile.max_losses,g_profile.threshold_eur,g_profile.reserve_pct);
   if(g_profile_report!=profile_report)
   {
      Print("FTMO Risk & Volume v1.10: ",profile_report);
      g_profile_report=profile_report;
   }
   {
      string details=StringFormat("\nFTMO day starts at %s (server time) | %d closed trades | %d qualifying SLs | gross losses %s %.2f",
                                   TimeToString(start,TIME_DATE|TIME_SECONDS),plan.trades,plan.losers,g_currency,plan.gross_losses)+loss_report;
      if(g_last_loss_report!=details)
      {
         Print("FTMO Risk & Volume v1.10: daily loss audit",details);
         g_last_loss_report=details;
      }
      if(plan.losers>=g_profile.max_losses)
      {
         ShowStatus(StringFormat("Daily SL limit (%d/%d)",plan.losers,g_profile.max_losses),false,details);
         return;
      }
   }
   // Planned entries divide the budget; they are not a hard trade-count cap.
   // The separate SL limit and remaining monetary risk govern further trades.
   double model_now=ModelBudget(balance,(FTMOPhase)g_profile.phase);
   if(plan.budget<=0 || model_now<=0)
      { ShowStatus("Risk cap zero / target reached",false); return; }
   double remaining=MathMax(0.0,plan.budget-plan.gross_losses);
   // Every realized loss reduces the allowance for ALL planned entries.
   // Wins do not restore consumed budget; keep the original planned divisor.
   double per_trade=MathFloor(remaining/plan.planned);
   double allowance=MathMin(remaining,MathMin(per_trade,MathFloor(model_now/plan.planned)));
   // Personal reserve above both official equity floors.
   allowance=MathMin(allowance,equity-g_equity_floor-g_reserve);
   allowance=MathMin(allowance,equity-(plan.start_balance-g_daily_limit)-g_reserve);
   allowance=MathFloor(MathMax(0.0,allowance));
   if(allowance<=0) { ShowStatus("Risk allowance exhausted",false); return; }
   RiskMarket m;
   if(!ReadMarket(now,info.observed_cost_per_lot,m,why))
      { ShowStatus(why=="" ? "Invalid market data" : why,true); return; }
   double lots[4];
   for(int i=0;i<SL_ROWS;i++)
      if(!MaxVolume(m,g_sl[i],allowance,lots[i]))
         { ShowStatus("Risk / margin estimate failed",true); return; }
   // Reject stale estimates if account changed during sizing.
   if(AccountKey()!=g_profile_identity || AccountInfoString(ACCOUNT_CURRENCY)!=g_currency ||
      PositionsTotal()>0 || OrdersTotal()>0 ||
      MathAbs(AccountInfoDouble(ACCOUNT_BALANCE)-balance)>MONEY_TOL ||
      MathAbs(AccountInfoDouble(ACCOUNT_EQUITY)-equity)>MONEY_TOL ||
      AccountInfoDouble(ACCOUNT_MARGIN_FREE)+MONEY_TOL<m.margin_free)
      { ShowStatus("Account changed; refreshing",true); return; }
   string tooltip=profile_report+"\n"+StringFormat("Amounts in %s | Morning budget: %.0f | Gross losses: %.2f | Remaining: %.2f | Per entry: %.0f | Closed trades: %d (planned %d) | SLs: %d/%d (> EUR %.2f) | Value per DAX pt/lot: %.4f | Est. margin/lot: %.2f | Current balance: %.2f | Spread: %.2f pts | Extra slippage: %.2f pts | Fees/lot: %.2f",
      g_currency,plan.budget,plan.gross_losses,remaining,allowance,plan.trades,plan.planned,plan.losers,g_profile.max_losses,g_profile.threshold_eur,m.loss_per_price_unit,m.margin_per_lot,balance,m.ask-m.bid,g_profile.slippage,m.cost_per_lot);
   for(int i=0;i<SL_ROWS;i++)
      SetLabel(i,SLPrefix(i)+(lots[i]>0 ? DoubleToString(lots[i],m.volume_digits)+" lots" : "NO TRADE"),tooltip);
   g_last_status="";
   RedrawIfChanged();
}

// Poll for changes frequently; avoid a full history scan on every tick.
void RefreshDisplayIfNeeded()
{
   static bool sampled=false;
   static bool last_connected=false;
   static long last_login=0;
   static string last_server="";
   static int last_positions=-1,last_orders=-1;
   static double last_balance=0.0,last_equity=0.0;
   static ulong last_refresh=0,fast_until=0;
   const ulong now=GetTickCount64();
   const bool connected=(bool)TerminalInfoInteger(TERMINAL_CONNECTED);
   const long login=AccountInfoInteger(ACCOUNT_LOGIN);
   const string server=AccountInfoString(ACCOUNT_SERVER);
   const int positions=PositionsTotal();
   const int orders=OrdersTotal();
   const double balance=AccountInfoDouble(ACCOUNT_BALANCE);
   const double equity=AccountInfoDouble(ACCOUNT_EQUITY);
   const bool flat=(positions==0 && orders==0);
   const bool changed=(!sampled || connected!=last_connected ||
      login!=last_login || server!=last_server ||
      positions!=last_positions || orders!=last_orders ||
      balance!=last_balance || (flat && equity!=last_equity));
   if(changed) fast_until=now+5000;
   sampled=true;
   last_connected=connected; last_login=login; last_server=server;
   last_positions=positions; last_orders=orders;
   last_balance=balance; last_equity=equity;
   const ulong elapsed=now-last_refresh;
   const bool retry=(flat && connected && now<fast_until &&
      StringFind(g_last_status,"WARNING")==0 && elapsed>=200);
   if(!changed && elapsed<1000 && !retry) return;
   last_refresh=now;
   UpdateDisplay();
}

int OnInit()
{
   g_sl[0]=InpStopLoss1; g_sl[1]=InpStopLoss2;
   g_sl[2]=InpStopLoss3; g_sl[3]=InpStopLoss4;
   for(int i=0;i<SL_ROWS;i++)
      if(!ValidNumber(g_sl[i]) || g_sl[i]<=0 || MathAbs(g_sl[i]-NormalizeDouble(g_sl[i],2))>1e-8)
         return INIT_PARAMETERS_INCORRECT;
   if(InpSettingsAccountLogin<0) return INIT_PARAMETERS_INCORRECT;
   g_profile_identity=""; g_profile_saved=false; g_profile_report="";
   if(!SetIndexBuffer(0,g_hidden,INDICATOR_DATA)) return INIT_FAILED;
   if(!PlotIndexSetInteger(0,PLOT_SHOW_DATA,false)) return INIT_FAILED;
   // Use the default filename as short name to avoid duplicated names.
   // Keep the version in the source properties and Experts log only.
   if(!EventSetMillisecondTimer(100)) return INIT_FAILED;
   g_active=true;
   Print("FTMO Risk & Volume v1.10 initialized. File: ",MQLInfoString(MQL_PROGRAM_NAME));
   RefreshDisplayIfNeeded();
   return INIT_SUCCEEDED;
}
// Check account changes on incoming ticks as well as the timer.
int OnCalculate(const int rates_total,const int prev_calculated,
                const int begin,const double &price[])
{
   if(prev_calculated==0) ArrayInitialize(g_hidden,EMPTY_VALUE);
   else if(rates_total>prev_calculated)
      for(int i=prev_calculated;i<rates_total;i++) g_hidden[i]=EMPTY_VALUE;
   if(g_active) RefreshDisplayIfNeeded();
   return rates_total;
}
void OnTimer() { RefreshDisplayIfNeeded(); }
void OnDeinit(const int reason)
{
   EventKillTimer();
   if(!g_active) return;
   for(int i=0;i<SL_ROWS;i++) ObjectDelete(0,LabelName(i));
   ChartRedraw();
}
//+--------------------------------------------------------------------------+
