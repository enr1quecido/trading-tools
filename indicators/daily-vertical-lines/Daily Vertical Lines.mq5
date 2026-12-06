//+------------------------------------------------------------------+
//| Daily Vertical Lines.mq5                                         |
//| Author: Enrique Briceno                                          |
//| Copyright (c) 2026 Enrique Briceno                               |
//| License: MIT (SPDX-License-Identifier: MIT)                      |
//| GitHub: https://github.com/enr1quecido/trading-tools              |
//| Draws up to two daily vertical lines at configurable Berlin times.         |
//| This indicator does not execute or manage trades.                |
//+------------------------------------------------------------------+
#property copyright "Copyright (c) 2026 Enrique Briceno"
#property link      "https://github.com/enr1quecido/trading-tools"
#property version   "1.02"
#property description "Daily vertical lines at configurable Berlin times."
#property strict
#property indicator_chart_window
#property indicator_buffers 0
#property indicator_plots   0

input group "General settings"
input int    InpDays  = 20;      // Number of calendar days

input group "Vertical line 1"
input bool   InpEnableLine1 = true; // Enable line 1
input string InpTime  = "09:30"; // Time (Berlin, HH:MM)
input color  InpColor = clrTeal; // Line color
input ENUM_LINE_STYLE InpStyle = STYLE_DASH; // Line style

input group "Vertical line 2"
input bool   InpEnableLine2 = false; // Enable line 2
input string InpTime2  = "10:30"; // Time (Berlin, HH:MM)
input color  InpColor2 = clrTeal; // Line color
input ENUM_LINE_STYLE InpStyle2 = STYLE_DASH; // Line style

int    g_hour = 0;
int    g_minute = 0;
int    g_hour2 = 0;
int    g_minute2 = 0;
string g_prefix = "";
bool   g_ftmo = false;

// Parse a strict 24-hour HH:MM value.
bool ParseTime(const string value, int &hour, int &minute)
{
   if(StringLen(value) != 5 || StringGetCharacter(value,2) != 58)
      return false;
   for(int i=0; i<5; i++)
   {
      if(i == 2) continue;
      ushort ch = StringGetCharacter(value,i);
      if(ch < 48 || ch > 57) return false;
   }
   hour   = (int)StringToInteger(StringSubstr(value,0,2));
   minute = (int)StringToInteger(StringSubstr(value,3,2));
   return (hour >= 0 && hour <= 23 && minute >= 0 && minute <= 59);
}

// Build a wall-clock timestamp without using the PC's timezone.
datetime MakeDate(const int year,const int month,const int day,const int hour=0)
{
   MqlDateTime d = {};
   d.year=year; d.mon=month; d.day=day; d.hour=hour;
   return StructToTime(d);
}

datetime LastSunday(const int year,const int month,const int hour)
{
   // March and October both have 31 days.
   datetime last = MakeDate(year,month,31,hour);
   MqlDateTime d;
   TimeToStruct(last,d);
   return last - d.day_of_week*86400;
}

datetime NthSunday(const int year,const int month,const int nth,const int hour)
{
   datetime first = MakeDate(year,month,1,hour);
   MqlDateTime d;
   TimeToStruct(first,d);
   return first + ((7-d.day_of_week)%7 + (nth-1)*7)*86400;
}

// Berlin: CET (UTC+1) and CEST (UTC+2), using EU DST rules.
int BerlinOffset(const datetime utc)
{
   MqlDateTime d;
   TimeToStruct(utc,d);
   datetime start = LastSunday(d.year,3,1);
   datetime end   = LastSunday(d.year,10,1);
   return (utc >= start && utc < end) ? 7200 : 3600;
}

bool BerlinToUTC(const datetime wall,datetime &utc)
{
   // Prefer the first occurrence of an ambiguous autumn hour.
   datetime summer = wall - 7200;
   if(summer + BerlinOffset(summer) == wall)
   {
      utc=summer;
      return true;
   }
   datetime winter = wall - 3600;
   if(winter + BerlinOffset(winter) == wall)
   {
      utc=winter;
      return true;
   }
   // The missing spring-transition hour has no valid UTC equivalent.
   return false;
}

// FTMO uses UTC+2/+3 and follows US seasonal clock changes.
// This date-based rule is intended for ordinary trading sessions;
// exact maintenance-hour transitions are not modelled.
int FTMOServerOffset(const datetime utc)
{
   MqlDateTime d;
   TimeToStruct(utc,d);
   datetime start = NthSunday(d.year,3,2,7);
   datetime end   = NthSunday(d.year,11,1,6);
   return (utc >= start && utc < end) ? 10800 : 7200;
}

// Other brokers: MT5 exposes the current offset, not its historical
// timezone policy. Assume it was constant throughout the lookback.
bool CurrentServerOffset(int &offset)
{
   if(!TerminalInfoInteger(TERMINAL_CONNECTED)) return false;
   datetime server = TimeTradeServer();
   datetime utc    = TimeGMT();
   if(server <= 0 || utc <= 0) return false;
   long difference = (long)server - (long)utc;
   offset = (int)MathRound((double)difference / 900.0)*900;
   return (offset >= -43200 && offset <= 50400 &&
           MathAbs((double)difference-offset) <= 120.0);
}

void SetLine(const string name,const datetime server_time,const datetime berlin_time,
             const color line_color,const ENUM_LINE_STYLE line_style)
{
   if(ObjectFind(0,name) < 0)
   {
      if(!ObjectCreate(0,name,OBJ_VLINE,0,server_time,0.0))
      {
         Print("Daily Vertical Lines: ObjectCreate failed: ",GetLastError());
         return;
      }
   }
   else if((datetime)ObjectGetInteger(0,name,OBJPROP_TIME,0) != server_time)
      ObjectMove(0,name,0,server_time,0.0);
   else
      return; // Existing object already has the requested position.

   ObjectSetInteger(0,name,OBJPROP_COLOR,line_color);
   ObjectSetInteger(0,name,OBJPROP_STYLE,line_style);
   ObjectSetInteger(0,name,OBJPROP_WIDTH,1);
   ObjectSetInteger(0,name,OBJPROP_RAY,true);
   ObjectSetInteger(0,name,OBJPROP_BACK,true);
   ObjectSetInteger(0,name,OBJPROP_SELECTABLE,false);
   ObjectSetInteger(0,name,OBJPROP_SELECTED,false);
   ObjectSetInteger(0,name,OBJPROP_HIDDEN,false);
   ObjectSetString(0,name,OBJPROP_TOOLTIP,
                   "Berlin: "+TimeToString(berlin_time,TIME_DATE|TIME_MINUTES));
}

void RefreshLines()
{
   if(g_prefix == "") return;
   int current_offset=0;
   if(!g_ftmo && !CurrentServerOffset(current_offset)) return;

   datetime utc_now = TimeGMT();
   if(utc_now <= 0) return;
   datetime berlin_now = utc_now + BerlinOffset(utc_now);
   MqlDateTime today;
   TimeToStruct(berlin_now,today);
   datetime midnight = MakeDate(today.year,today.mon,today.day);

   // Keep only dates in the rolling calendar-day window, including today.
   // Draw a line only when an actual M1 candle exists at the target time.
   string wanted[];
   ArrayResize(wanted,InpDays*2);
   int count=0;
   for(int day=0; day<InpDays; day++)
   {
      for(int line=1; line<=2; line++)
      {
         if((line==1 && !InpEnableLine1) || (line==2 && !InpEnableLine2))
            continue;
         int hour = (line==1) ? g_hour : g_hour2;
         int minute = (line==1) ? g_minute : g_minute2;
         datetime wall = midnight - day*86400 + hour*3600 + minute*60;
         datetime utc_target;
         if(!BerlinToUTC(wall,utc_target) || utc_target > utc_now) continue;
         int offset = g_ftmo ? FTMOServerOffset(utc_target) : current_offset;
         datetime server_target = utc_target + offset;
         // Require an exact M1 candle; skip missing timestamps.
         if(iBarShift(_Symbol,PERIOD_M1,server_target,true) < 0) continue;
         string name = g_prefix + IntegerToString(line) + "_" + IntegerToString((long)wall);
         wanted[count++] = name;
         color line_color = (line==1) ? InpColor : InpColor2;
         ENUM_LINE_STYLE line_style = (line==1) ? InpStyle : InpStyle2;
         SetLine(name,server_target,wall,line_color,line_style);
      }
   }

   // Do not remove existing in-window lines during history synchronization.
   bool synchronized = (bool)SeriesInfoInteger(_Symbol,PERIOD_M1,SERIES_SYNCHRONIZED);
   datetime oldest = midnight - (InpDays-1)*86400;
   for(int i=ObjectsTotal(0,0,OBJ_VLINE)-1; i>=0; i--)
   {
      string name=ObjectName(0,i,0,OBJ_VLINE);
      if(StringFind(name,g_prefix) != 0) continue;
      string suffix=StringSubstr(name,StringLen(g_prefix));
      int separator=StringFind(suffix,"_");
      if(separator < 0) continue;
      int line=(int)StringToInteger(StringSubstr(suffix,0,separator));
      if((line==1 && !InpEnableLine1) || (line==2 && !InpEnableLine2))
      {
         ObjectDelete(0,name);
         continue;
      }
      datetime wall=(datetime)StringToInteger(StringSubstr(suffix,separator+1));
      if(wall < oldest || wall >= midnight+86400)
      {
         ObjectDelete(0,name);
         continue;
      }
      if(!synchronized) continue;
      bool keep=false;
      for(int j=0; j<count; j++)
      {
         if(wanted[j] == name) { keep=true; break; }
      }
      if(!keep) ObjectDelete(0,name);
   }
   ChartRedraw(0);
}

int OnInit()
{
   if((InpEnableLine1 && !ParseTime(InpTime,g_hour,g_minute)) ||
      (InpEnableLine2 && !ParseTime(InpTime2,g_hour2,g_minute2)) ||
      InpDays < 1 || InpDays > 3650)
   {
      Print("Daily Vertical Lines: use HH:MM (00:00-23:59) and 1-3650 days.");
      return INIT_PARAMETERS_INCORRECT;
   }
   if(MQLInfoInteger(MQL_TESTER))
   {
      Print("Daily Vertical Lines: use a normal MT5 chart; tester clocks differ.");
      return INIT_FAILED;
   }
   string company = AccountInfoString(ACCOUNT_COMPANY)+" "+AccountInfoString(ACCOUNT_SERVER);
   StringToUpper(company);
   g_ftmo = (StringFind(company,"FTMO") >= 0);
   g_prefix = "DTL_"+IntegerToString((long)GetMicrosecondCount())+"_";
   IndicatorSetString(INDICATOR_SHORTNAME,"Daily Vertical Lines");
   if(!EventSetTimer(15))
   {
      Print("Daily Vertical Lines: timer initialization failed: ",GetLastError());
      return INIT_FAILED;
   }
   RefreshLines();
   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
   EventKillTimer();
   if(g_prefix != "") ObjectsDeleteAll(0,g_prefix,0,OBJ_VLINE);
   ChartRedraw(0);
}

void OnTimer()
{
   RefreshLines();
}

int OnCalculate(const int rates_total,const int prev_calculated,
                const datetime &time[],const double &open[],
                const double &high[],const double &low[],
                const double &close[],const long &tick_volume[],
                const long &volume[],const int &spread[])
{
   if(prev_calculated == 0) RefreshLines();
   return rates_total;
}
//+------------------------------------------------------------------+
