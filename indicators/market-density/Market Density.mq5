//+------------------------------------------------------------------+
//| Market Density.mq5                                               |
//| Author: Enrique Briceno                                          |
//| Copyright (c) 2026 Enrique Briceno                               |
//| License: MIT (SPDX-License-Identifier: MIT)                       |
//| GitHub: https://github.com/enr1quecido/trading-tools              |
//|                                                                  |
//| Continuous or daily ATR with optional automatic calibration.      |
//| This indicator does not execute or manage trades.                |
//+------------------------------------------------------------------+
#property copyright "Copyright (c) 2026 Enrique Briceno"
#property link      "https://github.com/enr1quecido/trading-tools"
#property version   "1.05"
#property description "Market volatility classification using native ATR and rolling percentiles."
#property strict
#property indicator_chart_window
#property indicator_buffers 0
#property indicator_plots   0

input group "ATR settings"
input int             ATRPeriod            = 6;
input ENUM_TIMEFRAMES ATRTimeframe         = PERIOD_M5;

input group "Automatic ATR calibration"
input bool            AutoCalibration         = true;
input int             CalibrationTradingDays  = 30; // Completed weekdays with session data

input group "Calibration sessions (Berlin, continuous mode)"
input int             SessionStartHour        = 8;
input int             SessionStartMinute      = 0;
input int             SessionEndHour          = 12;
input int             SessionEndMinute        = 0;
input bool            UseSecondSession        = false;
input int             SecondSessionStartHour   = 14;
input int             SecondSessionStartMinute = 0;
input int             SecondSessionEndHour    = 16;
input int             SecondSessionEndMinute  = 30;

input group "Manual ATR calibration (AutoCalibration=false)"
input double          MedianATR            = 39.0; // Median ATR (P50, reference only)
input double          LowDensityThreshold  = 33.0;
input double          HighDensityThreshold = 47.0;

input group "Classification mode and time (Berlin)"
input bool            ContinuousMode       = true;
// The hour and minute apply only when ContinuousMode=false.
input int             ClassificationHour   = 9;
input int             ClassificationMinute = 30;

enum ENUM_BROKER_DST_POLICY
  {
   BROKER_DST_US = 0,    // US daylight-saving dates (default: FTMO)
   BROKER_DST_EU = 1,    // European daylight-saving dates
   BROKER_DST_NONE = 2   // Fixed UTC offset all year
  };

input group "Broker server time (for automatic calibration / daily mode)"
input ENUM_BROKER_DST_POLICY BrokerDSTPolicy = BROKER_DST_US;
input int             BrokerWinterUTCMinutes = 120;
input int             BrokerSummerUTCMinutes = 180;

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
// The manual inputs are never overwritten. Classification uses these
// active values only after a successful calibration or in manual mode.
bool               g_calibrationReady = false;
double             g_activeLow = 0.0, g_activeMedian = 0.0, g_activeHigh = 0.0;
datetime           g_nextCalibrationAttempt = 0;
bool               g_calibrationWarning = false;
int                g_calibrationSamples = 0;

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

// Broker timestamps contain no timezone information. Use the configured
// policy for the date of each historical candle, not today's UTC offset.
// Defaults preserve the previous FTMO schedule (US DST, UTC+2/+3).
int BrokerOffset(datetime utc)
  {
   if(BrokerDSTPolicy==BROKER_DST_NONE ||
      BrokerWinterUTCMinutes==BrokerSummerUTCMinutes)
      return BrokerWinterUTCMinutes*60;
   bool summer=false;
   if(BrokerDSTPolicy==BROKER_DST_EU)
      summer=(BerlinOffset(utc)==7200);
   else
     {
      MqlDateTime d={};
      if(!TimeToStruct(utc,d)) return BrokerWinterUTCMinutes*60;
      datetime spring=CivilTime(d.year,3,NthSunday(d.year,3,2),7);
      datetime autumn=CivilTime(d.year,11,NthSunday(d.year,11,1),6);
      summer=(utc>=spring && utc<autumn);
     }
   return (summer?BrokerSummerUTCMinutes:BrokerWinterUTCMinutes)*60;
  }

datetime UTCToServer(datetime utc)
  {
   return utc+BrokerOffset(utc);
  }

datetime ServerToUTC(datetime server)
  {
   int winterOffset=BrokerWinterUTCMinutes*60;
   int summerOffset=BrokerSummerUTCMinutes*60;
   datetime winter=server-winterOffset;
   if(BrokerDSTPolicy==BROKER_DST_NONE || winterOffset==summerOffset)
      return winter;
   datetime summer=server-summerOffset;
   bool w=(BrokerOffset(winter)==winterOffset);
   bool s=(BrokerOffset(summer)==summerOffset);
   if(w==s) return 0; // Reject ambiguous/nonexistent server timestamps.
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

   // Never show a manual or yesterday's reference as today's auto value.
   if(ShowReferenceValue)
     {
      string reference=AutoCalibration?
                       "Reference ATR ("+IntegerToString(CalibrationTradingDays)+"D): ":
                       "Reference ATR: ";
      reference+=(g_calibrationReady?DoubleToString(g_activeMedian,2)+" pts":"NO DATA");
      if(!SetLabel(g_referenceLabel,reference,y)) ok=false;
      if(g_calibrationReady)
        {
         string detail="P25: "+DoubleToString(g_activeLow,4)+
                       " | P50: "+DoubleToString(g_activeMedian,4)+
                       " | P75: "+DoubleToString(g_activeHigh,4);
         if(AutoCalibration) detail+=" | Samples: "+IntegerToString(g_calibrationSamples);
         if(!ObjectSetString(0,g_referenceLabel,OBJPROP_TOOLTIP,detail)) ok=false;
        }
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
datetime ResolveTargetBar(const datetime cutoffUTC,const datetime midnightUTC)
  {
   if(cutoffUTC<=0 || midnightUTC<=0 ||
      g_periodSeconds<=0 || g_periodSeconds>=86400) return 0;
   datetime cutoffServer=UTCToServer(cutoffUTC);
   long seconds=(long)g_periodSeconds;
   datetime target=(datetime)(((long)cutoffServer/seconds)*seconds-seconds);
   datetime targetUTC=ServerToUTC(target);
   if(targetUTC<=0 || targetUTC<midnightUTC ||
      targetUTC+seconds>cutoffUTC ||
      cutoffUTC-(targetUTC+seconds)>=seconds) return 0;
   // Refuse candles crossing a server DST change.
   if(BrokerOffset(targetUTC)!=BrokerOffset(targetUTC+seconds-1)) return 0;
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
   g_targetBar=ResolveTargetBar(g_cutoffUTC,g_midnightUTC);
   g_lastContinuousBar=0;
   if(AutoCalibration)
     {
      g_calibrationReady=false;
      g_nextCalibrationAttempt=0;
      g_calibrationWarning=false;
      g_calibrationSamples=0;
     }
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

bool ValidClockInput(const int hour,const int minute)
  {
   return hour>=0 && hour<=23 && minute>=0 && minute<=59;
  }

int ClockMinutes(const int hour,const int minute)
  {
   return hour*60+minute;
  }

// A calibration observation must be wholly inside one enabled session.
// Session boundaries are same-day Berlin civil times. Overlapping
// windows are rejected during initialization to avoid weighting twice.
bool InCalibrationSession(const datetime openUTC,const datetime berlinDay)
  {
   datetime closeUTC=openUTC+g_periodSeconds;
   if(BerlinOffset(openUTC)!=BerlinOffset(closeUTC-1) ||
      BrokerOffset(openUTC)!=BrokerOffset(closeUTC-1)) return false;
   datetime localOpen=openUTC+BerlinOffset(openUTC);
   datetime localClose=localOpen+g_periodSeconds;
   int start=ClockMinutes(SessionStartHour,SessionStartMinute)*60;
   int end=ClockMinutes(SessionEndHour,SessionEndMinute)*60;
   if(localOpen>=berlinDay+start && localClose<=berlinDay+end) return true;
   if(!UseSecondSession) return false;
   start=ClockMinutes(SecondSessionStartHour,SecondSessionStartMinute)*60;
   end=ClockMinutes(SecondSessionEndHour,SecondSessionEndMinute)*60;
   return localOpen>=berlinDay+start && localClose<=berlinDay+end;
  }

// Inclusive, linearly interpolated percentiles (rank = p * (n - 1)).
// Equivalent to PERCENTILE.INC on the same observations.
double Percentile(const double &sorted[],const double p)
  {
   int n=ArraySize(sorted);
   double rank=p*(n-1);
   int lo=(int)MathFloor(rank);
   int hi=(int)MathCeil(rank);
   return sorted[lo]+(rank-lo)*(sorted[hi]-sorted[lo]);
  }

// Collect native ATR values, one observation per eligible closed candle.
// In snapshot mode collect exactly one scheduled candle per eligible day.
// The scan ends before today's Berlin midnight and never reads shift 0.
// A weekday counts only when at least one eligible candle is present.
// Missing ATR values are a data error, not a reason to cherry-pick older days.
bool CalculateCalibration(const datetime today)
  {
   if(g_atrHandle==INVALID_HANDLE) return false;
   datetime startUTC=BerlinToUTC(today-(long)(2*CalibrationTradingDays+14)*86400);
   datetime endUTC=BerlinToUTC(today);
   if(startUTC<=0 || endUTC<=0) return false;
   datetime startServer=UTCToServer(startUTC);
   datetime endServer=UTCToServer(endUTC)-1;
   datetime currentBar=iTime(_Symbol,g_atrTimeframe,0);
   if(currentBar<=0) return false;
   if(endServer>=currentBar) endServer=currentBar-1;
   if(startServer>endServer) return false;

   datetime times[];
   double atr[];
   ArraySetAsSeries(times,false);
   ArraySetAsSeries(atr,false);
   // The date-range overloads share the same bar-open timestamps and
   // both return the oldest element first. A request may initiate loading.
   int n=CopyTime(_Symbol,g_atrTimeframe,startServer,endServer,times);
   // The padded date range may exceed Max bars in chart even if the
   // required number of sessions fits. If that limit is already reached,
   // retry inside it; the later sample-count/warm-up checks still apply.
   if(n<=0)
     {
      long maxBars=TerminalInfoInteger(TERMINAL_MAXBARS);
      int available=Bars(_Symbol,g_atrTimeframe);
      if(maxBars>0 && available>=maxBars)
        {
         datetime firstAllowed=iTime(_Symbol,g_atrTimeframe,(int)(maxBars-1));
         if(firstAllowed>startServer && firstAllowed<=endServer)
           {
            startServer=firstAllowed;
            n=CopyTime(_Symbol,g_atrTimeframe,startServer,endServer,times);
           }
        }
     }
   if(n<=0 || !SeriesInfoInteger(_Symbol,g_atrTimeframe,SERIES_SYNCHRONIZED)) return false;
   if(CopyBuffer(g_atrHandle,0,startServer,endServer,atr)!=n) return false;
   if(!SeriesInfoInteger(_Symbol,g_atrTimeframe,SERIES_SYNCHRONIZED)) return false;
   if(Bars(_Symbol,g_atrTimeframe,startServer,endServer)!=n) return false;

   double samples[];
   if(ArrayResize(samples,n)!=n) return false;
   int count=0, days=0;
   datetime lastDay=0, oldestBar=0;
   datetime checkedDay=0, snapshotBar=0;
   bool weekday=false;
   for(int i=n-1;i>=0;i--)
     {
      if(i<n-1 && times[i]>=times[i+1]) return false;
      datetime utc=ServerToUTC(times[i]);
      if(utc<=0) continue; // Ambiguous broker DST time; never use it.
      datetime localDay=DayStart(utc+BerlinOffset(utc));
      if(localDay<=0 || localDay>=today || utc+g_periodSeconds>endUTC) continue;
      if(localDay!=checkedDay)
        {
         MqlDateTime d={};
         if(!TimeToStruct(localDay,d)) return false;
         checkedDay=localDay;
         weekday=(d.day_of_week>=1 && d.day_of_week<=5);
         if(!ContinuousMode && weekday)
           {
            datetime cutoff=BerlinToUTC(localDay+ClassificationHour*3600+ClassificationMinute*60);
            snapshotBar=ResolveTargetBar(cutoff,BerlinToUTC(localDay));
           }
        }
      if(!weekday) continue;
      bool eligible=ContinuousMode?InCalibrationSession(utc,localDay):
                                   (snapshotBar>0 && times[i]==snapshotBar);
      if(!eligible) continue;
      if(localDay!=lastDay)
        {
         if(days==CalibrationTradingDays) break;
         days++;
         lastDay=localDay;
        }
      double value=atr[i];
      if(!MathIsValidNumber(value) || value==EMPTY_VALUE || value<0.0) return false;
      samples[count++]=value;
      oldestBar=times[i];
     }
   if(days!=CalibrationTradingDays || count<=0) return false;
   // The oldest included day must not be truncated at the beginning of
   // the returned history. Require data extending before its midnight.
   datetime oldestMidnight=BerlinToUTC(lastDay);
   if(oldestMidnight<=0 || times[0]>=UTCToServer(oldestMidnight)) return false;
   // Avoid ATR's uninitialized prefix. Exact shifts also verify history
   // has not disappeared while the data was being copied.
   int oldestShift=iBarShift(_Symbol,g_atrTimeframe,oldestBar,true);
   if(oldestShift<1 || (long)BarsCalculated(g_atrHandle)<(long)oldestShift+ATRPeriod+1)
      return false;
   if(iBarShift(_Symbol,g_atrTimeframe,times[n-1],true)<1) return false;
   if(ArrayResize(samples,count)!=count || !ArraySort(samples)) return false;
   double low=Percentile(samples,0.25);
   double median=Percentile(samples,0.50);
   double high=Percentile(samples,0.75);
   if(!MathIsValidNumber(low) || !MathIsValidNumber(median) ||
      !MathIsValidNumber(high) || low<0.0 || low>median || median>high) return false;
   // Tied percentiles are valid (e.g. constant ATR); boundaries remain inclusive.
   g_activeLow=low;
   g_activeMedian=median;
   g_activeHigh=high;
   g_calibrationSamples=count;
   return true;
  }

bool EnsureCalibration(const datetime today,const datetime utcNow)
  {
   if(g_calibrationReady) return true;
   if(utcNow<g_nextCalibrationAttempt) return false;
   g_nextCalibrationAttempt=utcNow+15; // Nonblocking retry, not every tick.
   if(!CalculateCalibration(today))
     {
      if(!g_calibrationWarning)
        {
         Print("Market Density: automatic calibration not ready. Need ",
               CalibrationTradingDays," completed weekdays with eligible ATR data. ",
               "Check history, Max bars in chart, broker timezone and session settings. Retrying.");
         g_calibrationWarning=true;
        }
      return false;
     }
   g_calibrationReady=true;
   g_drawnState=-1;
   Print("Market Density [",_Symbol,"]: ",CalibrationTradingDays,
         " trading days, ",g_calibrationSamples," ATR samples; P25=",
         DoubleToString(g_activeLow,4),", P50=",DoubleToString(g_activeMedian,4),
         ", P75=",DoubleToString(g_activeHigh,4));
   return true;
  }

ENUM_DENSITY_STATE Classify(double value)
  {
   if(!g_calibrationReady) return DENSITY_NO_DATA;
   if(value<g_activeLow)  return DENSITY_LOW;
   if(value>g_activeHigh) return DENSITY_HIGH;
   return DENSITY_MEDIUM; // Both boundaries are inclusive.
  }

// Continuous mode uses the latest confirmed closed bar (shift 1).
// Reading this value is timezone-independent; automatic calibration
// separately uses Berlin session times and the configured broker policy.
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
   if(ContinuousMode && !AutoCalibration)
     {
      // Preserve timezone-independent manual continuous operation.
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
      if(AutoCalibration)
        {
         g_calibrationReady=false;
         g_nextCalibrationAttempt=0;
        }
      g_hasSnapshot=false;
      g_state=DENSITY_NO_DATA;
      g_drawnState=-1;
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

   // Recalibrate on initialization and at each new Berlin calendar day.
   // The sample itself excludes today, weekends, and open candles.
   if(AutoCalibration && !EnsureCalibration(day,utcNow))
     {
      g_hasSnapshot=false;
      g_state=DENSITY_NO_DATA;
      Render();
      return;
     }
   if(ContinuousMode)
     {
      RefreshContinuous();
      return;
     }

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
   if(ATRPeriod<1 ||
      !ValidClockInput(ClassificationHour,ClassificationMinute) ||
      FontName=="" || FontSize<1 || FontSize>100 ||
      XDistance<0 || XDistance>100000 || YDistance<0 || YDistance>100000)
     {
      Print("Market Density: invalid input settings.");
      return INIT_PARAMETERS_INCORRECT;
     }
   if(!AutoCalibration &&
      (!MathIsValidNumber(MedianATR) || MedianATR<0.0 ||
       !MathIsValidNumber(LowDensityThreshold) ||
       !MathIsValidNumber(HighDensityThreshold) || LowDensityThreshold<=0.0 ||
       LowDensityThreshold>=HighDensityThreshold))
     {
      Print("Market Density: invalid manual ATR calibration.");
      return INIT_PARAMETERS_INCORRECT;
     }
   if((AutoCalibration || !ContinuousMode) &&
      (BrokerWinterUTCMinutes< -720 || BrokerWinterUTCMinutes>840 ||
       BrokerSummerUTCMinutes< -720 || BrokerSummerUTCMinutes>840))
     {
      Print("Market Density: invalid broker UTC offsets.");
      return INIT_PARAMETERS_INCORRECT;
     }
   if(AutoCalibration)
     {
      if(CalibrationTradingDays<1 || CalibrationTradingDays>250)
        {
         Print("Market Density: CalibrationTradingDays must be 1 to 250.");
         return INIT_PARAMETERS_INCORRECT;
        }
      if(ContinuousMode)
        {
         int a=ClockMinutes(SessionStartHour,SessionStartMinute);
         int b=ClockMinutes(SessionEndHour,SessionEndMinute);
         int c=ClockMinutes(SecondSessionStartHour,SecondSessionStartMinute);
         int d=ClockMinutes(SecondSessionEndHour,SecondSessionEndMinute);
         if(!ValidClockInput(SessionStartHour,SessionStartMinute) ||
            !ValidClockInput(SessionEndHour,SessionEndMinute) || a>=b ||
            (UseSecondSession &&
             (!ValidClockInput(SecondSessionStartHour,SecondSessionStartMinute) ||
              !ValidClockInput(SecondSessionEndHour,SecondSessionEndMinute) ||
              c>=d || (a<d && c<b))))
           {
            Print("Market Density: calibration sessions must be same-day and non-overlapping.");
            return INIT_PARAMETERS_INCORRECT;
           }
        }
     }
   else
     {
      g_activeLow=LowDensityThreshold;
      g_activeMedian=MedianATR;
      g_activeHigh=HighDensityThreshold;
      g_calibrationReady=true;
     }
   g_atrTimeframe=(ATRTimeframe==PERIOD_CURRENT)?_Period:ATRTimeframe;
   g_periodSeconds=PeriodSeconds(g_atrTimeframe);
   if(g_periodSeconds<=0)
     {
      Print("Market Density: invalid ATR timeframe.");
      return INIT_PARAMETERS_INCORRECT;
     }
   if(AutoCalibration && g_periodSeconds>=86400)
     {
      Print("Market Density: automatic session calibration requires an intraday ATR timeframe.");
      return INIT_PARAMETERS_INCORRECT;
     }
   if(AutoCalibration && ContinuousMode &&
      (ClockMinutes(SessionEndHour,SessionEndMinute)-ClockMinutes(SessionStartHour,SessionStartMinute))*60<g_periodSeconds &&
      (!UseSecondSession ||
       (ClockMinutes(SecondSessionEndHour,SecondSessionEndMinute)-
        ClockMinutes(SecondSessionStartHour,SecondSessionStartMinute))*60<g_periodSeconds))
     {
      Print("Market Density: no calibration session is long enough for the ATR timeframe.");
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
