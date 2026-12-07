//+------------------------------------------------------------------+
//| Market Density.mq5                                               |
//| Author: Enrique Briceno                                          |
//| Copyright (c) 2026 Enrique Briceno                               |
//| License: MIT (SPDX-License-Identifier: MIT)                       |
//| GitHub: https://github.com/enr1quecido/trading-tools              |
//|                                                                  |
//| Continuous or daily ATR snapshot.                                |
//| This indicator does not execute or manage trades.                |
//+------------------------------------------------------------------+
#property copyright "Copyright (c) 2026 Enrique Briceno"
#property link      "https://github.com/enr1quecido/trading-tools"
#property version   "1.04"
#property description "Continuous or daily market volatility classification using native ATR."
#property strict
#property indicator_chart_window
#property indicator_buffers 0
#property indicator_plots   0

input group "ATR settings"
input int             ATRPeriod            = 6;
input ENUM_TIMEFRAMES ATRTimeframe         = PERIOD_M5;
// Recalculate P25, P50 and P75 from the last 250 trading sessions.
// Use the same instrument, ATR period, timeframe and sampling schedule.
// Continuous mode needs calibration across the intended trading hours.
input group "ATR calibration - Review monthly or quarterly"
input double          MedianATR            = 39.0; // Median ATR (P50, reference only)
input double          LowDensityThreshold  = 33.0;
input double          HighDensityThreshold = 47.0;

input group "Classification mode and time (Berlin)"
input bool            ContinuousMode       = true;
// The hour and minute apply only when ContinuousMode=false.
input int             ClassificationHour   = 9;
input int             ClassificationMinute = 30;

input group "Text appearance"
input string          FontName             = "Arial";
input int             FontSize             = 8;
input color           TextColor            = clrDarkSlateGray;
input int             XDistance            = 15;
input int             YDistance            = 20;
input bool            ShowATRValue         = true;
input bool            ShowReferenceValue   = true;

enum ENUM_DENSITY_STATE
  {
   DENSITY_WAITING,
   DENSITY_NO_DATA,
   DENSITY_LOW,
   DENSITY_MEDIUM,
   DENSITY_HIGH
  };

int                g_atrHandle = INVALID_HANDLE;
ENUM_TIMEFRAMES    g_atrTimeframe = PERIOD_M5;
int                g_periodSeconds = 0;
string             g_statusLabel = "", g_referenceLabel = "", g_valueLabel = "";
datetime           g_day = 0, g_cutoffUTC = 0, g_midnightUTC = 0;
datetime           g_targetBar = 0;
datetime           g_lastContinuousBar = 0;
datetime           g_lastRefreshUTC = 0;
bool               g_hasSnapshot = false;
double             g_atrValue = 0.0;
ENUM_DENSITY_STATE g_state = DENSITY_WAITING;
ENUM_DENSITY_STATE g_snapshotState = DENSITY_WAITING;
int                g_drawnState = -1;

// Civil timestamps represent calendar dates without a timezone.
// Berlin helpers adapted from 5M Candle 9 AM v1.03.
datetime CivilTime(int year,int month,int day,int hour=0)
  {
   MqlDateTime d={};
   d.year=year; d.mon=month; d.day=day; d.hour=hour;
   return StructToTime(d);
  }

datetime DayStart(datetime value)
  {
   MqlDateTime d={};
   if(!TimeToStruct(value,d)) return 0;
   return CivilTime(d.year,d.mon,d.day);
  }

int LastSunday(int year,int month)
  {
   datetime last=CivilTime(month==12?year+1:year,
                           month==12?1:month+1,1)-86400;
   MqlDateTime d={};
   if(!TimeToStruct(last,d)) return 0;
   return d.day-d.day_of_week;
  }

int NthSunday(int year,int month,int occurrence)
  {
   MqlDateTime d={};
   if(!TimeToStruct(CivilTime(year,month,1),d)) return 0;
   return 1+(7-d.day_of_week)%7+7*(occurrence-1);
  }

// EU: last Sunday of March/October, 01:00 UTC.
int BerlinOffset(datetime utc)
  {
   MqlDateTime d={};
   if(!TimeToStruct(utc,d)) return 0;
   datetime spring=CivilTime(d.year,3,LastSunday(d.year,3),1);
   datetime autumn=CivilTime(d.year,10,LastSunday(d.year,10),1);
   return (utc>=spring && utc<autumn)?7200:3600;
  }

// Reject nonexistent or repeated civil times rather than guess.
datetime BerlinToUTC(datetime civil)
  {
   datetime winter=civil-3600;
   datetime summer=civil-7200;
   bool w=(BerlinOffset(winter)==3600);
   bool s=(BerlinOffset(summer)==7200);
   if(w==s) return 0;
   return w?winter:summer;
  }

// FTMO MT5: UTC+2 in winter, UTC+3 in summer, on US DST dates.
// FTMO's published 2026 platform transitions: 07:00 UTC in March,
// 06:00 UTC in November. These occur during Sunday maintenance.
// Assumes the same policy remains in effect; not a generic broker clock.
int FTMOOffset(datetime utc)
  {
   MqlDateTime d={};
   if(!TimeToStruct(utc,d)) return 0;
   datetime spring=CivilTime(d.year,3,NthSunday(d.year,3,2),7);
   datetime autumn=CivilTime(d.year,11,NthSunday(d.year,11,1),6);
   return (utc>=spring && utc<autumn)?10800:7200;
  }

datetime UTCToServer(datetime utc)
  {
   return utc+FTMOOffset(utc);
  }

datetime ServerToUTC(datetime server)
  {
   datetime winter=server-7200;
   datetime summer=server-10800;
   bool w=(FTMOOffset(winter)==7200);
   bool s=(FTMOOffset(summer)==10800);
   if(w==s) return 0;
   return w?winter:summer;
  }

datetime ReadUTC()
  {
   // In the tester TimeGMT() is simulated SERVER time, not UTC.
   if(MQLInfoInteger(MQL_TESTER))
      return ServerToUTC(TimeCurrent());
   // Works even during quiet markets; requires a correct Windows clock.
   return TimeGMT();
  }

// Legacy versions generated names from ChartID and a microsecond counter.
// A chart/template saved with such objects can restore them on restart.
// Match only the exact old naming scheme, including optional collision Xs.
bool IsLegacyNumber(const string value)
  {
   int length=StringLen(value);
   if(length==0) return false;
   int start=(StringGetCharacter(value,0)=='-')?1:0;
   if(start==length) return false;
   for(int i=start;i<length;i++)
     {
      ushort ch=StringGetCharacter(value,i);
      if(ch<'0' || ch>'9') return false;
     }
   return true;
  }

bool IsLegacyLabel(const string name)
  {
   if(StringFind(name,"MD_")!=0) return false;
   string parts[];
   if(StringSplit(name,'_',parts)!=4) return false;
   if(!IsLegacyNumber(parts[1]) || !IsLegacyNumber(parts[2])) return false;
   string suffix=parts[3];
   int pos=0;
   while(pos<StringLen(suffix) && StringGetCharacter(suffix,pos)=='X') pos++;
   suffix=StringSubstr(suffix,pos);
   return (suffix=="STATUS" || suffix=="ATR");
  }

// One Market Density instance per chart. Clean up orphaned labels only
// from older versions, even when the restored chart has a new ChartID.
void RemoveLegacyLabels()
  {
   for(int i=ObjectsTotal(0,0,OBJ_LABEL)-1;i>=0;i--)
     {
      string name=ObjectName(0,i,0,OBJ_LABEL);
      if(IsLegacyLabel(name)) ObjectDelete(0,name);
     }
  }

// Only the three fixed labels belonging to this indicator are removed.
void DeleteObjects()
  {
   if(g_statusLabel!="") ObjectDelete(0,g_statusLabel);
   if(g_referenceLabel!="") ObjectDelete(0,g_referenceLabel);
   if(g_valueLabel!="") ObjectDelete(0,g_valueLabel);
  }

bool SetLabel(const string name,const string value,const int y)
  {
   if(ObjectFind(0,name)<0)
     {
      if(!ObjectCreate(0,name,OBJ_LABEL,0,0,0)) return false;
     }
   bool ok=true;
   if(!ObjectSetInteger(0,name,OBJPROP_CORNER,CORNER_RIGHT_UPPER)) ok=false;
   if(!ObjectSetInteger(0,name,OBJPROP_ANCHOR,ANCHOR_RIGHT_UPPER)) ok=false;
   if(!ObjectSetInteger(0,name,OBJPROP_XDISTANCE,XDistance)) ok=false;
   if(!ObjectSetInteger(0,name,OBJPROP_YDISTANCE,y)) ok=false;
   if(!ObjectSetInteger(0,name,OBJPROP_COLOR,TextColor)) ok=false;
   if(!ObjectSetInteger(0,name,OBJPROP_FONTSIZE,FontSize)) ok=false;
   if(!ObjectSetInteger(0,name,OBJPROP_BACK,false)) ok=false;
   if(!ObjectSetInteger(0,name,OBJPROP_SELECTABLE,false)) ok=false;
   if(!ObjectSetInteger(0,name,OBJPROP_SELECTED,false)) ok=false;
   if(!ObjectSetInteger(0,name,OBJPROP_HIDDEN,true)) ok=false;
   if(!ObjectSetString(0,name,OBJPROP_FONT,FontName)) ok=false;
   if(!ObjectSetString(0,name,OBJPROP_TOOLTIP,"\n")) ok=false;
   if(!ObjectSetString(0,name,OBJPROP_TEXT,value)) ok=false;
   return ok;
  }

string StateText(ENUM_DENSITY_STATE state)
  {
   switch(state)
     {
      case DENSITY_WAITING: return "WAITING";
      case DENSITY_LOW:     return "LOW";
      case DENSITY_MEDIUM:  return "MEDIUM";
      case DENSITY_HIGH:    return "HIGH";
      default:              return "NO DATA";
     }
  }

void Render()
  {
   if(g_drawnState==(int)g_state) return;
   bool ok=SetLabel(g_statusLabel,"MARKET DENSITY: "+StateText(g_state),YDistance);

   // Each row is an independent, right-aligned OBJ_LABEL.
   int dpi=(int)TerminalInfoInteger(TERMINAL_SCREEN_DPI);
   if(dpi<=0) dpi=96;
   int lineHeight=(int)MathCeil(FontSize*dpi/72.0)+8;
   int y=YDistance+lineHeight;

   // The configured median is a reference, even while waiting for data.
   if(ShowReferenceValue)
     {
      string reference="Reference ATR: "+DoubleToString(MedianATR,2)+" pts";
      if(!SetLabel(g_referenceLabel,reference,y)) ok=false;
      y+=lineHeight;
     }
   else if(ObjectFind(0,g_referenceLabel)>=0)
     {
      if(!ObjectDelete(0,g_referenceLabel)) ok=false;
     }

   bool showValue=ShowATRValue && g_hasSnapshot &&
                  (g_state==DENSITY_LOW || g_state==DENSITY_MEDIUM || g_state==DENSITY_HIGH);
   if(showValue)
     {
      string value="Current ATR: "+DoubleToString(g_atrValue,2)+" pts";
      if(!SetLabel(g_valueLabel,value,y)) ok=false;
     }
   else if(ObjectFind(0,g_valueLabel)>=0)
     {
      if(!ObjectDelete(0,g_valueLabel)) ok=false;
     }
   if(ok) g_drawnState=(int)g_state;
   ChartRedraw(0);
  }

// Resolve the exact scheduled bar, not a nearby bar across a gap.
// Intraday MT5 bars are aligned to the broker's midnight/time grid.
// Daily and longer periods cannot supply a completed same-day bar.
datetime ResolveTargetBar()
  {
   if(g_cutoffUTC<=0 || g_midnightUTC<=0 ||
      g_periodSeconds<=0 || g_periodSeconds>=86400) return 0;
   datetime cutoffServer=UTCToServer(g_cutoffUTC);
   long seconds=(long)g_periodSeconds;
   datetime target=(datetime)(((long)cutoffServer/seconds)*seconds-seconds);
   datetime targetUTC=ServerToUTC(target);
   if(targetUTC<=0 || targetUTC<g_midnightUTC ||
      targetUTC+seconds>g_cutoffUTC ||
      g_cutoffUTC-(targetUTC+seconds)>=seconds) return 0;
   // Refuse candles crossing a server DST change.
   if(FTMOOffset(targetUTC)!=FTMOOffset(targetUTC+seconds-1)) return 0;
   return target;
  }

void ResetDay(datetime day)
  {
   g_day=day;
   g_hasSnapshot=false;
   g_atrValue=0.0;
   g_state=DENSITY_WAITING;
   g_snapshotState=DENSITY_WAITING;
   g_drawnState=-1;
   g_midnightUTC=BerlinToUTC(day);
   g_cutoffUTC=BerlinToUTC(day+ClassificationHour*3600+ClassificationMinute*60);
   g_targetBar=ResolveTargetBar();
  }

bool ReadATR(const datetime targetBar,double &value)
  {
   if(targetBar<=0 || g_atrHandle==INVALID_HANDLE) return false;
   // exact=true prevents substitution of another candle.
   int shift=iBarShift(_Symbol,g_atrTimeframe,targetBar,true);
   if(shift<1) return false; // Never read the current/forming bar.
   if(iTime(_Symbol,g_atrTimeframe,shift)!=targetBar) return false;
   double atr[1];
   // Time range with identical endpoints selects the exact opening time.
   // Unlike a shift-based request, this remains fixed if a new bar opens.
   if(CopyBuffer(g_atrHandle,0,targetBar,targetBar,atr)!=1) return false;
   if(!SeriesInfoInteger(_Symbol,g_atrTimeframe,SERIES_SYNCHRONIZED)) return false;
   shift=iBarShift(_Symbol,g_atrTimeframe,targetBar,true);
   if(shift<1 || (long)BarsCalculated(g_atrHandle)<(long)shift+ATRPeriod+1) return false;
   if(!MathIsValidNumber(atr[0]) || atr[0]==EMPTY_VALUE || atr[0]<0.0) return false;
   value=atr[0]; // Native ATR in PRICE units; never divide by _Point.
   return true;
  }

ENUM_DENSITY_STATE Classify(double value)
  {
   if(value<LowDensityThreshold)  return DENSITY_LOW;
   if(value>HighDensityThreshold) return DENSITY_HIGH;
   return DENSITY_MEDIUM; // Both boundaries are inclusive.
  }

// Continuous mode uses the latest confirmed closed bar (shift 1).
// It does not depend on Berlin time or the broker's UTC offset.
void RefreshContinuous()
  {
   datetime target=iTime(_Symbol,g_atrTimeframe,1);
   if(target<=0 || !SeriesInfoInteger(_Symbol,g_atrTimeframe,SERIES_SYNCHRONIZED))
     {
      g_hasSnapshot=false;
      g_state=DENSITY_NO_DATA;
      Render();
      return;
     }
   // Reuse the last valid value until another ATR candle closes.
   if(g_hasSnapshot && target==g_lastContinuousBar)
     {
      Render();
      return;
     }
   double value=0.0;
   if(!ReadATR(target,value) || iTime(_Symbol,g_atrTimeframe,1)!=target)
     {
      // History/ATR may still be loading, or a new candle may have opened.
      // Retry on the next refresh without displaying an unconfirmed value.
      g_hasSnapshot=false;
      g_state=DENSITY_NO_DATA;
      Render();
      return;
     }
   g_lastContinuousBar=target;
   g_atrValue=value;
   g_hasSnapshot=true;
   g_state=Classify(value);
   // Refresh the ATR text even if LOW/MEDIUM/HIGH has not changed.
   g_drawnState=-1;
   Render();
  }

void Refresh()
  {
   if(ContinuousMode)
     {
      // In visual testing use simulated server time only for throttling.
      datetime now=MQLInfoInteger(MQL_TESTER)?TimeCurrent():TimeGMT();
      if(now>0 && now==g_lastRefreshUTC) return;
      g_lastRefreshUTC=now;
      RefreshContinuous();
      return;
     }
   datetime utcNow=ReadUTC();
   if(utcNow<=0)
     {
      g_state=DENSITY_NO_DATA;
      Render();
      return;
     }
   if(utcNow==g_lastRefreshUTC) return;
   g_lastRefreshUTC=utcNow;
   datetime berlinNow=utcNow+BerlinOffset(utcNow);
   datetime day=DayStart(berlinNow);
   if(day<=0)
     {
      g_state=DENSITY_NO_DATA;
      Render();
      return;
     }
   if(day!=g_day) ResetDay(day);

   if(g_hasSnapshot)
     {
      // Keep the first successfully retrieved snapshot for this day.
      g_state=g_snapshotState;
      Render();
      return;
     }

   // A DST-ambiguous/nonexistent configured time is intentionally invalid.
   if(g_cutoffUTC<=0)
     {
      datetime civilCutoff=day+ClassificationHour*3600+ClassificationMinute*60;
      g_state=(berlinNow<civilCutoff)?DENSITY_WAITING:DENSITY_NO_DATA;
      Render();
      return;
     }
   if(utcNow<g_cutoffUTC)
     {
      g_state=DENSITY_WAITING;
      Render();
      return;
     }

   double value=0.0;
   if(ReadATR(g_targetBar,value))
     {
      g_atrValue=value;
      g_hasSnapshot=true;
      g_snapshotState=Classify(value);
      g_state=g_snapshotState;
     }
   else
      g_state=DENSITY_NO_DATA; // Retry automatically if history is loading.
   Render();
  }

int OnInit()
  {
   if(ATRPeriod<1 || !MathIsValidNumber(LowDensityThreshold) ||
      !MathIsValidNumber(HighDensityThreshold) || LowDensityThreshold<=0.0 ||
      LowDensityThreshold>=HighDensityThreshold ||
      ClassificationHour<0 || ClassificationHour>23 ||
      ClassificationMinute<0 || ClassificationMinute>59 ||
      FontName=="" || FontSize<1 || FontSize>100 ||
      XDistance<0 || XDistance>100000 || YDistance<0 || YDistance>100000)
     {
      Print("Market Density: invalid input settings.");
      return INIT_PARAMETERS_INCORRECT;
     }
   g_atrTimeframe=(ATRTimeframe==PERIOD_CURRENT)?_Period:ATRTimeframe;
   g_periodSeconds=PeriodSeconds(g_atrTimeframe);
   if(g_periodSeconds<=0)
     {
      Print("Market Density: invalid ATR timeframe.");
      return INIT_PARAMETERS_INCORRECT;
     }
   ResetLastError();
   g_atrHandle=iATR(_Symbol,g_atrTimeframe,ATRPeriod);
   if(g_atrHandle==INVALID_HANDLE)
     {
      Print("Market Density: iATR creation failed. Error ",GetLastError());
      return INIT_FAILED;
     }
   IndicatorSetString(INDICATOR_SHORTNAME,"Market Density");

   // Timer checks for newly closed candles and scheduled midnight resets. In the
   // visual tester, OnCalculate follows simulated time instead.
   if(!MQLInfoInteger(MQL_TESTER) && !EventSetTimer(1))
     {
      Print("Market Density: timer could not start. Error ",GetLastError());
      return INIT_FAILED;
     }
   // Object names are chart-local. Keep them stable across midnight,
   // terminal restarts, timeframe changes and indicator reinitialization.
   // SetLabel() updates a restored label instead of creating a duplicate.
   g_statusLabel="MarketDensity_STATUS";
   g_referenceLabel="MarketDensity_REFERENCE";
   g_valueLabel="MarketDensity_ATR";
   RemoveLegacyLabels();
   g_drawnState=-1;
   Refresh();
   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   EventKillTimer();
   if(g_atrHandle!=INVALID_HANDLE)
     {
      IndicatorRelease(g_atrHandle);
      g_atrHandle=INVALID_HANDLE;
     }
   DeleteObjects();
   ChartRedraw(0);
  }

void OnTimer()
  {
   Refresh();
  }

int OnCalculate(const int rates_total,const int prev_calculated,
                const datetime &time[],const double &open[],
                const double &high[],const double &low[],const double &close[],
                const long &tick_volume[],const long &volume[],const int &spread[])
  {
   // In live operation the one-second timer is sufficient. Initial
   // calculation and tester ticks also trigger a throttled refresh.
   if(prev_calculated==0 || MQLInfoInteger(MQL_TESTER)) Refresh();
   return rates_total;
  }
//+------------------------------------------------------------------+
