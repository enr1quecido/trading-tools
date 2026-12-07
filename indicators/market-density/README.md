# Market Density — v1.04

A MetaTrader 5 indicator that uses the native Average True Range (ATR) to classify market volatility as LOW, MEDIUM or HIGH. It does not execute or manage trades.

## Installation

Download [Market Density.mq5](Market%20Density.mq5). In MT5, select File > Open Data Folder, copy the file to MQL5/Indicators, open it in MetaEditor and compile with F7. Attach one instance of the indicator per chart.

## Classification modes

- **ContinuousMode = true (default):** uses the latest confirmed closed ATR candle and updates whenever a new one closes. This mode does not require broker time-zone conversion.
- **ContinuousMode = false:** takes a daily ATR snapshot at the configured Berlin time (09:30 by default), using the last completed candle. The snapshot remains unchanged until Berlin midnight.

## Default calibration

The initial values are based on GER40, ATR(6) on M5, measured at 09:30 Berlin time using the last completed candle (09:25). They are not universal values.

| Input | Default | Meaning |
| --- | ---: | --- |
| LowDensityThreshold | 33.0 | 25th percentile (P25) |
| MedianATR | 39.0 | Median (P50), reference only |
| HighDensityThreshold | 47.0 | 75th percentile (P75) |

LOW: ATR below the lower threshold. MEDIUM: ATR between the thresholds, inclusive. HIGH: ATR above the upper threshold.

The median is a manual reference value. Changing it alone does not change the classification.

## Chart display

The default appearance is Arial, font size 8, DarkSlateGray, right-aligned in the upper-right corner. Example:

```
MARKET DENSITY: LOW
Reference ATR: 39.00 pts
Current ATR: 28.50 pts
```

ShowReferenceValue and ShowATRValue independently control the two ATR lines. Fixed object names and legacy label cleanup prevent leftover labels from previous versions. Use one instance per chart. Existing .set files may override the new appearance defaults.

## Recalibrate monthly or quarterly

1. Collect native ATR values from the last 250 valid trading sessions, using the same instrument, data source, ATR period, timeframe and sampling schedule. In daily mode, collect one snapshot per session at the configured classification time. In continuous mode, collect completed-candle ATR values across the intended trading hours.
2. Calculate the 25th, 50th and 75th percentiles of those observations.
3. Enter those three values in the ATR calibration input group.

Use native ATR price units, without dividing by the instrument's point size. Recalibrate whenever the instrument, ATR settings or sampling schedule changes. The indicator does not calculate the percentiles automatically. The original 09:30 thresholds should be recalibrated for continuous mode.

## Time and broker compatibility

Continuous mode uses the latest confirmed closed candle, regardless of broker time zone. If the market is closed, no new candles are available and the last confirmed value may remain visible.

For daily snapshot mode, the default classification time is 09:30 Berlin time, with automatic European daylight-saving conversion. The code assumes a broker server offset of UTC+2 in winter and UTC+3 in summer, switching on US daylight-saving dates. Brokers using other server schedules require a code adjustment for daily mode; verify compatibility before relying on it. A correct Windows clock is required in live daily mode.

In daily mode, before classification time the label shows WAITING; if the exact completed candle is unavailable, it shows NO DATA and retries. Daily or longer ATR timeframes do not produce a same-day snapshot.

## License

Copyright (c) 2026 Enrique Briceno. MIT — see the [repository license](../../LICENSE).
