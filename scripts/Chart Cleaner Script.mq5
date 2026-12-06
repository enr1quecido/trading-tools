//+------------------------------------------------------------------+
//| Chart Cleaner Script.mq5                                         |
//| Author: Enrique Briceno                                          |
//| Removes ONLY chart objects from H1 Volume/Close Levels and       |
//| Instrument Name. Remove relevant indicators before running.     |
//+------------------------------------------------------------------+
#property copyright "Copyright (c) 2026 Enrique Briceno"
#property link      "https://github.com/enr1quecido/trading-tools"
#property version   "1.01"
#property strict
#property script_show_inputs

//+------------------------------------------------------------------+
//| Delete objects belonging to one indicator by their name prefix.  |
//+------------------------------------------------------------------+
int DeleteMatchingObjects(const string prefix)
  {
   ResetLastError();
   const int removed = ObjectsDeleteAll(0, prefix, 0, -1);
   if(removed < 0)
      PrintFormat("Chart Cleaner Script: could not delete '%s' objects (error %d).",
                  prefix, GetLastError());
   return removed;
  }

//+------------------------------------------------------------------+
//| Script entry point                                               |
//+------------------------------------------------------------------+
void OnStart()
  {
   int count = 0;
   int result;

   result = DeleteMatchingObjects("H1VolumeLevels_");
   if(result >= 0) count += result;

   result = DeleteMatchingObjects("H1CloseLevels_");
   if(result >= 0) count += result;

   result = DeleteMatchingObjects("H1VLevels126_");
   if(result >= 0) count += result;

   result = DeleteMatchingObjects("InstrumentName_Label_");
   if(result >= 0) count += result;

   ChartRedraw(0);
   PrintFormat("Chart Cleaner Script: removed %d object(s) from chart %s.", count, _Symbol);
  }
//+------------------------------------------------------------------+