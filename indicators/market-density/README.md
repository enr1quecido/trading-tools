# Market Density — v1.05

A MetaTrader 5 indicator that uses the native Average True Range (ATR) to classify market volatility as LOW, MEDIUM or HIGH. Automatic calibration adapts the thresholds to the instrument and recent historical volatility. The indicator does not execute or manage trades.

## Installation

Download [Market Density.mq5](Market%20Density.mq5). In MT5, select File > Open Data Folder, copy the file to MQL5/Indicators, open it in MetaEditor and compile with F7. Attach one instance of the indicator per chart.

## Automatic calibration (default)

Set AutoCalibration = true. No CSV export, tick data export or manual monthly percentile calculation is required.

The indicator retrieves native ATR values from the last 30 completed weekdays with eligible session data (configurable from 1 to 250 days). It excludes today's data, weekends and forming candles. It calculates inclusive, linearly interpolated percentiles from the eligible observations on initialization and at each new Berlin calendar day.

| Percentile | Purpose |
| --- | --- |
| P25 | Lower classification threshold |
| P50 | Median ATR (reference value) |
| P75 | Upper classification threshold |

LOW: ATR below P25. MEDIUM: ATR between P25 and P75, inclusive. HIGH: ATR above P75.

Thirty days is an initial lookback choice, not a proven optimal period.

## Default settings

| Input | Default |
| --- | --- |
| ATRPeriod | 6 |
| ATRTimeframe | PERIOD_M5 |
| AutoCalibration | true |
| CalibrationTradingDays | 30 |
| ContinuousMode | true |
| SessionStartHour / SessionStartMinute | 08:00 |
| SessionEndHour / SessionEndMinute | 12:00 |
| UseSecondSession | false |
| SecondSessionStartHour / SecondSessionStartMinute | 14:00 |
| SecondSessionEndHour / SecondSessionEndMinute | 16:30 |
| ClassificationHour / ClassificationMinute | 09:30 |

All session and classification times are Berlin local time. Session windows must be within one day and must not overlap.

For GER40 morning trading, the default session can be used. For US100 morning and afternoon trading, enable UseSecondSession and adjust the hours to match your trading routine. Both enabled windows contribute observations to one pooled calibration; they do not produce separate thresholds. The sessions filter historical calibration observations, not the hours during which continuous classification is displayed.

## Classification modes

- **ContinuousMode = true (default):** uses the latest confirmed closed ATR candle and updates when a new one closes. Automatic calibration includes candles wholly within the configured historical session windows.
- **ContinuousMode = false:** takes a daily ATR snapshot at the configured Berlin time (09:30 by default), using the scheduled completed candle. Automatic calibration in this mode uses one matching snapshot per eligible historical day rather than the session windows. The daily snapshot remains unchanged until Berlin midnight.

## Manual calibration

Set AutoCalibration = false to use these editable inputs instead:

| Input | Default |
| --- | ---: |
| LowDensityThreshold | 33.0 |
| MedianATR | 39.0 |
| HighDensityThreshold | 47.0 |

These legacy defaults were calibrated for GER40 ATR(6) on M5 at 09:30 Berlin time. They are not universal and should not be assumed appropriate for continuous mode or other instruments. The median is a reference only and does not determine the classification. Manual inputs are not overwritten by automatic calibration.

## Chart display

The default appearance is Arial, font size 8, DarkSlateGray, right-aligned in the upper-right corner. Illustrative display:

```
MARKET DENSITY: LOW
Reference ATR (30D): 39.00 pts
Current ATR: 28.50 pts
```

ShowReferenceValue and ShowATRValue independently control the two ATR lines. ATR is expressed in native price units, without dividing by the instrument's point size. The calculated percentiles and sample count are reported in the Experts tab and in the reference label tooltip. Fixed object names and legacy label cleanup prevent leftover labels from previous versions. Use one instance per chart. Existing .set files may override defaults.

## Broker time and historical data

For automatic calibration and daily snapshot mode, configure the broker server's historical time-zone policy correctly:

| Input | Default |
| --- | --- |
| BrokerDSTPolicy | BROKER_DST_US |
| BrokerWinterUTCMinutes | 120 |
| BrokerSummerUTCMinutes | 180 |

The defaults follow UTC+2 in winter and UTC+3 in summer, switching on US daylight-saving dates. European daylight-saving dates (BROKER_DST_EU) and fixed offsets (BROKER_DST_NONE) are also supported. A fixed offset uses BrokerWinterUTCMinutes. These settings are manual, not auto-detected. Berlin daylight-saving conversion is automatic. A correct Windows clock is required in live operation.

Automatic calibration requires an intraday ATR timeframe and sufficient historical data. If calibration is unavailable, the indicator displays NO DATA and retries, rather than silently using manual thresholds. Check the Experts tab, historical data availability, MT5's Max bars in chart setting, session times and broker offsets if this persists.

A weekday counts when it contains eligible historical data; missing candles can reduce the observation count. In continuous mode, if the market is closed, the latest confirmed ATR may remain visible.

Manual continuous mode does not require broker time-zone conversion.

## Validation

Review the reported sample count and percentiles against your broker history before relying on the indicator. MetaEditor compilation and live MT5 verification of this version have not been independently confirmed.

## License

Copyright (c) 2026 Enrique Briceno. MIT — see the [repository license](../../LICENSE).
