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

## License

MIT. See the [repository license](../../LICENSE).
