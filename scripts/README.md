# Chart Cleaner Script

Version 1.01 — MetaTrader 5 script by Enrique Briceno.

Removes leftover chart objects created by **H1 Volume Levels**, **H1 Close Levels**, and **Instrument Name**. For example, it can remove a symbol label that remains visible after you remove the Instrument Name indicator.

This is a one-time cleanup script. It does not execute or manage trades.

## What it removes

The script deletes objects on the **current chart's main window** when their names begin with any of these prefixes:

| Object prefix | Source |
| --- | --- |
| `H1VolumeLevels_` | H1 Volume Levels |
| `H1CloseLevels_` | H1 Close Levels |
| `H1VLevels126_` | H1 Volume Levels (older naming) |
| `InstrumentName_Label_` | Instrument Name |

Objects with other names are left alone. Any unrelated object with one of these exact prefixes will also be deleted.

## Installation

1. Download [Chart Cleaner Script.mq5](Chart%20Cleaner%20Script.mq5).
2. In MetaTrader 5, select **File > Open Data Folder** and copy the file to `MQL5/Scripts`.
3. Open it in **MetaEditor** and press **F7** to compile.
4. In MT5, open **Navigator > Scripts** (refresh if necessary).

## Usage

1. Remove the affected indicator from the chart first (**Ctrl+I** opens the Indicators List).
2. Drag **Chart Cleaner Script** from Navigator onto that chart.
3. Check that the unwanted labels or levels have disappeared. The **Experts** tab reports the number of deleted objects.

**Important:** If the originating indicator is still running, it may recreate its objects after cleanup. The script does not uninstall indicators or remove objects from other charts. Run it separately on each affected chart.

## Limitations

- Only objects in the main chart window (`subwindow 0`) with the listed prefixes are targeted.
- The script does not remove all chart drawings or objects.
- It does not require configurable inputs.

## License

MIT. See the [repository license](../LICENSE).
