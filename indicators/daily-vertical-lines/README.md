# Daily Vertical Lines

Version 1.02 — MetaTrader 5 indicator by Enrique Briceno.

Draws up to two independently configurable vertical background lines at daily Berlin times. It does not execute or manage trades.

## Default inputs

| Setting | Line 1 | Line 2 |
| --- | --- | --- |
| Enabled | true | false |
| Berlin time (HH:MM) | 09:30 | 10:30 |
| Color | Teal | Teal |
| Style | Dashed | Dashed |

The shared lookback is 20 calendar days, including today. A line is drawn only when an exact M1 candle exists at the selected time. Lines are refreshed automatically and expired lines are removed.

## Installation

1. Download [Daily Vertical Lines.mq5](Daily%20Vertical%20Lines.mq5).
2. In MT5, select File > Open Data Folder and copy the file to MQL5/Indicators.
3. Open the source in MetaEditor and compile with F7.
4. Attach the indicator to a normal MT5 chart and configure the Inputs tab.

## Time zone and limitations

Berlin summer and winter time are handled automatically. The source includes a specific FTMO server-offset rule based on US seasonal clock changes. For other brokers, the current server offset is assumed constant over the historical lookback; verify placement around daylight-saving transitions. Missing M1 history can prevent lines from appearing. The indicator is not intended for the Strategy Tester.

## Monthly Market Density calibration (companion indicator)

When using Daily Vertical Lines alongside the [Market Density indicator](../market-density/Market%20Density.mq5), review and recalculate all three ATR reference values on the first trading day of each month.

Reference values for DAX (GER40), as of December 2026:

| Market Density input | Percentile | Reference value (price points) |
| --- | --- | ---: |
| `LowDensityThreshold` | P25 (25th percentile) | 33 |
| `MedianATR` | P50 (median) | 39 |
| `HighDensityThreshold` | P75 (75th percentile) | 47 |

Use the same methodology every month:

- Instrument: DAX (GER40), using a consistent broker/data source.
- ATR timeframe: M5.
- ATR period: 6, using native MT5 ATR.
- Snapshot time: 09:30 Berlin local time, using the last completed M5 candle (09:25–09:30).
- Historical sample: the previous 250 completed trading sessions with valid snapshots.

Calculate P25, P50 and P75 from these daily ATR observations, update all three inputs in Market Density, and keep the values unchanged for the rest of the month. Updating only the median does not change the density classification: the lower and upper thresholds determine the classification.

These values are specific to the stated calibration and are not universal settings for other instruments or timeframes. Daily Vertical Lines itself does not calculate ATR or require monthly recalibration.

## License

MIT. See the [repository license](../../LICENSE).
