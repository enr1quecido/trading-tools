# 5M Candle 9 AM

Version 1.03 — MetaTrader 5 indicator by Enrique Briceno.

Displays a horizontal price level based on the 09:00–09:05 Berlin-time M5 candle for the current trading day. It does not execute or manage trades.

## How it works

- Bullish candle (close above open): draws a line at the candle's high.
- Bearish candle (close below open): draws a line at the candle's low.
- Doji (close equals open): no line is drawn.
- The indicator waits until the candle has closed and a later M5 bar exists before drawing the level.
- The line starts retrospectively at the first available chart candle of the broker's day and ends at the next broker midnight by default.
- The label appears below the line, anchored to the second available chart candle of the day when possible.
- The level is removed at its configured endpoint, and the indicator resets automatically for the next day. It does not display historical daily levels.

The line is a visual reference, not a trading signal. Although it extends back to the start of the day, its price is not known before the 09:00 candle closes.

## Default inputs

| Input | Default | Description |
| --- | --- | --- |
| `InpEndAt` | `END_CHART_MIDNIGHT` | End at broker midnight or select `END_BERLIN_MIDNIGHT` for Berlin midnight. |
| `InpAutoBrokerUTCOffset` | true | Detect the broker's UTC offset automatically on live charts. |
| `InpBrokerWinterUTCMinutes` | 120 | Manual winter server offset (UTC+2). |
| `InpBrokerSummerUTCMinutes` | 180 | Manual summer server offset (UTC+3). |
| `InpBrokerFollowsEuropeanDST` | true | Assume the broker follows European daylight-saving transitions when adjusting offsets. |
| `InpLineColor` | Red | Level color. |
| `InpLineStyle` | Dotted | Level style. |
| `InpLineWidth` | 1 | Line width; non-solid styles use width 1. |
| `InpShowLabel` | true | Show the text label. |
| `InpLabelText` | 9 AM Candle (5M) | Label text. |
| `InpTextColor` | Red | Label color. |
| `InpFont` | Arial | Label font. |
| `InpFontSize` | 9 | Label font size. |

## Installation

1. Download [5M Candle 9 AM.mq5](5M%20Candle%209%20AM.mq5).
2. In MT5, select **File > Open Data Folder** and copy the file to `MQL5/Indicators`.
3. Open the source in MetaEditor (F4 from MT5) and compile with F7.
4. In MT5, open an M5 chart for your chosen instrument.
5. In **Navigator > Indicators**, locate **5M Candle 9 AM** and attach it to the chart. Configure the Inputs tab if necessary. If the indicator is not listed, refresh the Navigator.

## Time zone and limitations

Berlin summer and winter time (CEST/CET) are handled automatically. The 09:00 opening time refers to Berlin, not broker time. The recommended chart timeframe is M5; the calculation always uses M5 data, while drawing anchors use the displayed chart timeframe.

Automatic broker-offset detection requires a connected terminal and an accurate computer clock. Verify the selected candle against your broker's chart, particularly around daylight-saving transitions. Brokers may follow different seasonal clock rules. If necessary, disable automatic detection and configure the correct manual broker offsets.

For visual Strategy Tester use, set `InpAutoBrokerUTCOffset=false` and supply the correct broker offsets for the test period. Missing exact M5 history, a market closure, or unavailable clock information can prevent the level from appearing. No substitute candle is used.

If an updated indicator still shows the old layout, remove and reattach it after compilation; restart MT5 if necessary.

## License

MIT. See the [repository license](../../LICENSE).
