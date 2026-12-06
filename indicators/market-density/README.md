# Market Density — v1.01

A MetaTrader 5 indicator that takes a daily snapshot of the native Average True Range (ATR) and classifies market volatility as LOW, MEDIUM or HIGH. It does not execute or manage trades.

## Installation

Download [Market Density.mq5](Market%20Density.mq5). In MT5, select File > Open Data Folder, copy the file to MQL5/Indicators, open it in MetaEditor and compile with F7. Attach the indicator to a chart.

## Default calibration

The initial values are based on GER40, ATR(6) on M5, measured at 09:30 Berlin time using the last completed candle (09:25). They are not universal values.

| Input | Default | Meaning |
| --- | ---: | --- |
| LowDensityThreshold | 33.0 | 25th percentile (P25) |
| MedianATR | 39.0 | Median (P50), reference only |
| HighDensityThreshold | 47.0 | 75th percentile (P75) |

LOW: ATR below the lower threshold. MEDIUM: ATR between the thresholds, inclusive. HIGH: ATR above the upper threshold.

The median is a manual reference value. Changing it alone does not change the classification.

## Recalibrate monthly or quarterly

1. Collect the ATR snapshot for the last 250 valid trading sessions, using the same instrument, data source, ATR period, timeframe and classification time.
2. Calculate the 25th, 50th and 75th percentiles of those daily values.
3. Enter those three values in the ATR calibration input group.

Use native ATR price units, without dividing by the instrument's point size. Recalibrate whenever the instrument, ATR settings or classification time changes. The indicator does not calculate the percentiles automatically.

## Time and broker compatibility

The default classification time is 09:30 Berlin time, with automatic European daylight-saving conversion. The code assumes a broker server offset of UTC+2 in winter and UTC+3 in summer, switching on US daylight-saving dates. Brokers using other server schedules require a code adjustment; verify compatibility before relying on the indicator. A correct Windows clock is required in live operation.

The snapshot remains unchanged until Berlin midnight. Before classification time, the label shows WAITING; if the exact completed candle is unavailable, it shows NO DATA and retries. Daily or longer ATR timeframes do not produce a same-day snapshot.

## License

Copyright (c) 2026 Enrique Briceno. MIT — see the [repository license](../../LICENSE).
