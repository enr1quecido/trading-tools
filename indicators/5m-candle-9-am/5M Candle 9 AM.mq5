//+------------------------------------------------------------------+
//| 5M Candle 9 AM.mq5                                               |
//| Author: Enrique Briceno                                          |
//| Copyright (c) 2026 Enrique Briceno                               |
//| License: MIT (see LICENSE file when published)                   |
//| GitHub: https://github.com/enr1quecido/trading-tools              |
//|                                                                  |
//| Today's 09:00 Berlin M5 candle: bullish high / bearish low.     |
//| This indicator does not execute or manage trades.                |
//+------------------------------------------------------------------+
#property copyright "Copyright (c) 2026 Enrique Briceno"
#property link      "https://github.com/enr1quecido/trading-tools"
#property version   "1.03"
#property description "Today's 09:00 Berlin M5 candle directional wick level."
#property strict
#property indicator_chart_window
#property indicator_buffers 0
#property indicator_plots   0

enum ENUM_9AM_MIDNIGHT
  {
   END_CHART_MIDNIGHT  = 0, // Next MT5 broker-day separator
   END_BERLIN_MIDNIGHT = 1  // Next midnight in Berlin
  };

input group "Time settings"
input ENUM_9AM_MIDNIGHT InpEndAt = END_CHART_MIDNIGHT;
input bool InpAutoBrokerUTCOffset = true; // Live: detect broker UTC offset
input int InpBrokerWinterUTCMinutes = 120; // Manual winter offset
input int InpBrokerSummerUTCMinutes = 180; // Manual summer offset
input bool InpBrokerFollowsEuropeanDST = true;

input group "Line appearance"
input color InpLineColor = clrRed;
input ENUM_LINE_STYLE InpLineStyle = STYLE_DOT;
input int InpLineWidth = 1; // Non-solid lines use width 1

input group "Text appearance"
input bool InpShowLabel = true;
input string InpLabelText = "9 AM Candle (5M)";
input color InpTextColor = clrRed;
input string InpFont = "Arial";
input int InpFontSize = 9;

string g_line="",g_label="";
datetime g_day=0,g_candleOpen=0,g_lineStart=0,g_end=0;
// Graphical anchors use actual chart bars, not a possibly missing midnight bar.
datetime g_firstBar=0,g_labelTime=0;
double g_price=0.0;
bool g_resolved=false,g_hasLevel=false,g_clockWarning=false;
datetime g_lastTickRefresh=0;

// Civil timestamps represent calendar dates without a timezone.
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
   TimeToStruct(last,d);
   return d.day-d.day_of_week;
  }

// European summer time starts/ends at 01:00 UTC on the last Sunday.
int BerlinOffset(datetime utc)
  {
   MqlDateTime d={};
   TimeToStruct(utc,d);
   datetime spring=CivilTime(d.year,3,LastSunday(d.year,3),1);
   datetime autumn=CivilTime(d.year,10,LastSunday(d.year,10),1);
   return (utc>=spring && utc<autumn)?7200:3600;
  }

// Only 09:00 and midnight are requested; both are unambiguous in Berlin.
datetime BerlinToUTC(datetime civil)
  {
   datetime winter=civil-3600;
   datetime summer=civil-7200;
   bool w=(BerlinOffset(winter)==3600);
   bool s=(BerlinOffset(summer)==7200);
   if(w==s) return 0;
   return w?winter:summer;
  }

int ManualBrokerOffset(datetime utc)
  {
   return 60*((InpBrokerFollowsEuropeanDST && BerlinOffset(utc)==7200)?
              InpBrokerSummerUTCMinutes:InpBrokerWinterUTCMinutes);
  }

bool ReadClock(datetime &utcNow,int &brokerOffset)
  {
   bool tester=(bool)MQLInfoInteger(MQL_TESTER);
   datetime serverNow=tester?TimeCurrent():TimeTradeServer();
   if(serverNow<=0) return false;

   if(!InpAutoBrokerUTCOffset)
     {
      if(!tester)
        {
         utcNow=TimeGMT();
         if(utcNow<=0) return false;
         brokerOffset=ManualBrokerOffset(utcNow);
         return true;
        }
      // TimeGMT is simulated server time in the tester. Resolve UTC
      // from the configured broker offsets instead.
      datetime winter=serverNow-InpBrokerWinterUTCMinutes*60;
      if(!InpBrokerFollowsEuropeanDST ||
         InpBrokerWinterUTCMinutes==InpBrokerSummerUTCMinutes)
        {
         utcNow=winter;
         brokerOffset=InpBrokerWinterUTCMinutes*60;
         return utcNow>0;
        }
      datetime summer=serverNow-InpBrokerSummerUTCMinutes*60;
      bool w=(BerlinOffset(winter)==3600);
      bool s=(BerlinOffset(summer)==7200);
      if(w==s) return false; // Ambiguous/nonexistent broker DST hour.
      utcNow=w?winter:summer;
      brokerOffset=ManualBrokerOffset(utcNow);
      return utcNow>0;
     }

   if(tester || !TerminalInfoInteger(TERMINAL_CONNECTED)) return false;
   utcNow=TimeGMT();
   if(utcNow<=0) return false;
   int diff=(int)(serverNow-utcNow);
   // Server estimates can differ from UTC by a few seconds. Round to
   // a 15-minute timezone increment and reject implausible readings.
   int rounded=(int)MathRound((double)diff/900.0)*900;
   if(MathAbs(diff-rounded)>120 || rounded< -43200 || rounded>50400)
      return false;
   brokerOffset=rounded;
   return true;
  }

datetime UTCToBroker(datetime utc,datetime now,int offsetNow)
  {
   if(!InpAutoBrokerUTCOffset) return utc+ManualBrokerOffset(utc);
   int offset=offsetNow;
   if(InpBrokerFollowsEuropeanDST)
      offset+=BerlinOffset(utc)-BerlinOffset(now);
   return utc+offset;
  }

void DeleteObjects()
  {
   if(g_line!="") ObjectDelete(0,g_line);
   if(g_label!="") ObjectDelete(0,g_label);
  }

void ResetLevel()
  {
   DeleteObjects();
   g_resolved=false;
   g_hasLevel=false;
   g_price=0.0;
   g_firstBar=0;
   g_labelTime=0;
  }

// Find the first real bar of the broker day on the displayed timeframe.
// A CFD may have no 00:00 bar; anchoring to a missing timestamp can
// position the drawing on the preceding day's chart bars.
bool ResolveDrawingAnchors()
  {
   if(g_firstBar>0 && g_labelTime>0) return true;
   MqlRates dayBars[];
   ArraySetAsSeries(dayBars,false);
   int copied=CopyRates(_Symbol,_Period,g_lineStart,g_candleOpen,dayBars);
   if(copied<1 || dayBars[0].time<g_lineStart ||
      dayBars[0].time>g_candleOpen)
      return false; // Retry when the chart history is available.

   g_firstBar=dayBars[0].time;
   // One real chart bar of padding puts the label inside the day.
   g_labelTime=(copied>=2)?dayBars[1].time:g_firstBar;
   return true;
  }

bool DrawLine()
  {
   if(ObjectFind(0,g_line)>=0) return true;
   if(!ObjectCreate(0,g_line,OBJ_TREND,0,g_firstBar,g_price,g_end,g_price))
      return false;
   ObjectSetInteger(0,g_line,OBJPROP_RAY_LEFT,false);
   ObjectSetInteger(0,g_line,OBJPROP_RAY_RIGHT,false);
   ObjectSetInteger(0,g_line,OBJPROP_COLOR,InpLineColor);
   ObjectSetInteger(0,g_line,OBJPROP_STYLE,InpLineStyle);
   ObjectSetInteger(0,g_line,OBJPROP_WIDTH,InpLineStyle==STYLE_SOLID?InpLineWidth:1);
   ObjectSetInteger(0,g_line,OBJPROP_BACK,false);
   ObjectSetInteger(0,g_line,OBJPROP_SELECTABLE,false);
   ObjectSetInteger(0,g_line,OBJPROP_HIDDEN,true);
   ObjectSetString(0,g_line,OBJPROP_TOOLTIP,
                   InpLabelText+" | "+DoubleToString(g_price,_Digits));
   return true;
  }

// Match Session Highs & Lows: time/price text with an upper-left anchor.
// Use a real bar inside the broker day, one bar after the first when
// available, so the text extends rightward and below the level.
bool PositionLabel()
  {
   if(!InpShowLabel || InpLabelText=="")
      return ObjectFind(0,g_label)>=0 && ObjectDelete(0,g_label);

   if(ObjectFind(0,g_label)>=0)
     {
      if(ObjectGetInteger(0,g_label,OBJPROP_TIME,0)!=(long)g_labelTime)
         return ObjectMove(0,g_label,0,g_labelTime,g_price);
      return false;
     }
   if(!ObjectCreate(0,g_label,OBJ_TEXT,0,g_labelTime,g_price)) return false;
   ObjectSetInteger(0,g_label,OBJPROP_ANCHOR,ANCHOR_LEFT_UPPER);
   ObjectSetString(0,g_label,OBJPROP_TEXT,InpLabelText);
   ObjectSetString(0,g_label,OBJPROP_FONT,InpFont);
   ObjectSetInteger(0,g_label,OBJPROP_FONTSIZE,InpFontSize);
   ObjectSetInteger(0,g_label,OBJPROP_COLOR,InpTextColor);
   ObjectSetInteger(0,g_label,OBJPROP_BACK,false);
   ObjectSetInteger(0,g_label,OBJPROP_SELECTABLE,false);
   ObjectSetInteger(0,g_label,OBJPROP_HIDDEN,true);
   ObjectSetString(0,g_label,OBJPROP_TOOLTIP,"\n");
   return true;
  }

void Refresh()
  {
   datetime utcNow=0;
   int offset=0;
   if(!ReadClock(utcNow,offset))
     {
      if(!g_clockWarning)
        {
         Print("5M Candle 9 AM: cannot verify broker UTC offset. Check connection/PC clock. In tester, use manual broker offsets.");
         g_clockWarning=true;
        }
      if(g_hasLevel || g_resolved)
        {
         ResetLevel();
         ChartRedraw(0);
        }
      return;
     }
   g_clockWarning=false;
   datetime today=DayStart(utcNow+BerlinOffset(utcNow));
   datetime openUTC=BerlinToUTC(today+9*3600);
   datetime nextMidnightUTC=BerlinToUTC(today+86400);
   if(today<=0 || openUTC<=0 || nextMidnightUTC<=0) return;
   datetime candleOpen=UTCToBroker(openUTC,utcNow,offset);
   // Separate the signal candle from the graphical line's starting time.
   datetime lineStart=DayStart(candleOpen);
   datetime end=InpEndAt==END_BERLIN_MIDNIGHT?
                UTCToBroker(nextMidnightUTC,utcNow,offset):lineStart+86400;
   if(lineStart<=0 || candleOpen<lineStart || end<=candleOpen) return;
   bool changed=false;
   if(today!=g_day || candleOpen!=g_candleOpen ||
      lineStart!=g_lineStart || end!=g_end)
     {
      ResetLevel();
      g_day=today;
      g_candleOpen=candleOpen;
      g_lineStart=lineStart;
      g_end=end;
      changed=true;
     }

   // The chart day can end before Berlin midnight (e.g. FTMO).
   // Do not leave a level or floating label visible after its endpoint.
   if(UTCToBroker(utcNow,utcNow,offset)>=g_end)
     {
      if(g_hasLevel || g_resolved)
        { ResetLevel(); changed=true; }
      if(changed) ChartRedraw(0);
      return;
     }

   // 09:00 means the candle OPENING at 09:00, confirmed at 09:05.
   if(utcNow<openUTC+PeriodSeconds(PERIOD_M5))
     {
      if(changed) ChartRedraw(0);
      return;
     }

   if(!g_resolved)
     {
      MqlRates candle[];
      int copied=CopyRates(_Symbol,PERIOD_M5,g_candleOpen,g_candleOpen,candle);
      // Do not substitute the closest bar if the exact candle is missing.
      if(copied!=1 || candle[0].time!=g_candleOpen)
        {
         if(changed) ChartRedraw(0);
         return; // Retry when M5 history becomes available.
        }
      // Require a later M5 bar so a forming candle is never used.
      if(iBarShift(_Symbol,PERIOD_M5,g_candleOpen,true)<1)
        {
         if(changed) ChartRedraw(0);
         return;
        }
      g_resolved=true;
      if(candle[0].close>candle[0].open)
        { g_price=candle[0].high; g_hasLevel=true; }
      else if(candle[0].close<candle[0].open)
        { g_price=candle[0].low; g_hasLevel=true; }
      // Exact doji: no directional level today.
     }

   if(g_hasLevel && ResolveDrawingAnchors())
     {
      if(ObjectFind(0,g_line)<0 && DrawLine()) changed=true;
      if(ObjectFind(0,g_line)>=0 && PositionLabel()) changed=true;
     }
   if(changed) ChartRedraw(0);
  }

int OnInit()
  {
   if(InpBrokerWinterUTCMinutes< -720 || InpBrokerWinterUTCMinutes>840 ||
      InpBrokerSummerUTCMinutes< -720 || InpBrokerSummerUTCMinutes>840 ||
      InpLineWidth<1 || InpLineWidth>5 || InpFontSize<6 || InpFontSize>36 ||
      InpFont=="")
     {
      Print("5M Candle 9 AM: invalid inputs.");
      return INIT_PARAMETERS_INCORRECT;
     }
   if((bool)MQLInfoInteger(MQL_TESTER) && InpAutoBrokerUTCOffset)
     {
      Print("5M Candle 9 AM: set InpAutoBrokerUTCOffset=false for visual testing.");
      return INIT_PARAMETERS_INCORRECT;
     }
   string prefix="M5C9AM_"+IntegerToString(ChartID())+"_"+
                 IntegerToString((long)GetMicrosecondCount())+"_";
   // Avoid sharing chart objects with another instance of this indicator.
   while(ObjectFind(0,prefix+"LINE")>=0 || ObjectFind(0,prefix+"LABEL")>=0)
      prefix+="X";
   g_line=prefix+"LINE";
   g_label=prefix+"LABEL";
   IndicatorSetString(INDICATOR_SHORTNAME,"5M Candle 9 AM");
   if(!EventSetTimer(2))
     {
      Print("5M Candle 9 AM: timer could not start. Error ",GetLastError());
      return INIT_FAILED;
     }
   Refresh();
   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   EventKillTimer();
   DeleteObjects();
   ChartRedraw(0);
  }

void OnTimer(){Refresh();}

void OnChartEvent(const int id,const long &lparam,
                  const double &dparam,const string &sparam)
  {
   if(id==CHARTEVENT_CHART_CHANGE) Refresh();
  }

int OnCalculate(const int rates_total,const int prev_calculated,
                const datetime &time[],const double &open[],
                const double &high[],const double &low[],const double &close[],
                const long &tick_volume[],const long &volume[],const int &spread[])
  {
   // Refresh at most once per server second on ticks; timer handles
   // quiet markets and midnight resets without incoming chart ticks.
   datetime now=TimeCurrent();
   if(prev_calculated==0 || now!=g_lastTickRefresh)
     {
      g_lastTickRefresh=now;
      Refresh();
     }
   return rates_total;
  }
//+------------------------------------------------------------------+
