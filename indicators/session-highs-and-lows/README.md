# Session Highs & Lows

Version 1.54 — MetaTrader 5 indicator by Enrique Briceno.

Displays the highest and lowest prices of completed, configurable Asia, Europe and USA trading sessions. It is a visual analysis tool and does not execute or manage trades.

## Features

- Calculates session highs and lows from completed M5 candles, regardless of the chart timeframe.
- Displays historical session levels as horizontal lines ending at the next broker-server midnight after the session end.
- Places editable text labels below the leftmost visible part of each line, adjusting to chart scrolling, zooming, resizing and timeframe changes. Labels are hidden when their corresponding levels are outside the visible chart.
- Supports independent session visibility and colors, configurable line styles and optional BUY/SELL breakout levels.
- Supports Berlin time, UTC and broker-server time.

## Default session inputs

All times below use Berlin local time (CET/CEST) by default. These are configurable analysis windows, not official exchange opening hours.

| Session | Enabled | Start | End | Color | High label | Low label |
| --- | --- | --- | --- | --- | --- | --- |
| Asia | true | 00:10 | 07:00 | Dark Orange | High Asia | Low Asia |
| Europe | false | 07:00 | 09:00 | Dodger Blue | High Europe | Low Europe |
| USA | false | 13:00 | 22:00 | Sea Green | High USA | Low USA |

## Installation

1. Download [Session Highs & Lows.mq5](Session%20Highs%20%26%20Lows.mq5) using GitHub's raw file download option.
2. In MT5, select File > Open Data Folder and copy the file to MQL5/Indicators.
3. Open the source in MetaEditor and compile with F7. Check that compilation finishes without errors.
4. In MT5, refresh Navigator > Indicators if necessary.
5. Drag Session Highs & Lows onto the desired chart and configure the Inputs tab.

## How to use

Select the timezone first, enable the sessions you want to display, and enter the start and end times in HH:MM format using five-minute increments.

By default, the Asia session is enabled. After 07:00 Berlin time, provided the full session data is available, the indicator displays the highest and lowest prices recorded from 00:10 through the last completed M5 candle before 07:00.

Historical lines are drawn back to the session start (clipped to the broker day containing the session end when necessary). They become available only after the session has completed; they must not be interpreted as levels known during that session.

## Other inputs

| Setting | Default | Description |
| --- | --- | --- |
| InpMaxCandles | 1000 | Maximum M5 candles to scan; 24–50,000 allowed |
| InpShowText | true | Show level names |
| InpShowStatus | false | Show diagnostic information, including European range status |
| InpShowBuySellLevels | false | Display optional breakout thresholds |
| InpBreakoutBufferPips | 1.0 | Distance above the high and below the low |
| InpMinValidRangePips | 8.0 | Lower bound for European range diagnostic |
| InpMaxValidRangePips | 20.0 | Upper bound for European range diagnostic |
| InpHighLineStyle / InpLowLineStyle | STYLE_DOT | Dotted high and low lines |
| InpLineWidth | 1 | Line width; non-solid lines use width 1 |
| InpBreakoutColor | clrDarkOrange | Optional breakout line and label color |
| InpObjectTag | SessionHighsLows | Object identifier; use distinct tags for multiple instances on the same chart |

Session times, all six high/low names and each session color can be changed independently in Inputs. The European range diagnostic does not filter out the displayed high/low levels.

The breakout buffer uses the indicator's Forex-style pip convention (ten symbol points for three- or five-digit quotes, one symbol point otherwise). Verify the actual price distance for indices and other non-Forex instruments. The optional breakout labels and European diagnostic status contain fixed default-distance/range wording in v1.54, even if those inputs are changed.

## Timezone and broker settings

| Timezone | Behavior |
| --- | --- |
| SESSION_TIME_BERLIN (default) | Berlin time with automatic European summer/winter clock changes |
| SESSION_TIME_UTC | UTC without seasonal clock changes |
| SESSION_TIME_BROKER | Times entered directly in the broker's chart clock |

MT5 chart timestamps remain in broker-server time in all modes.

For Berlin or UTC mode:

- InpUseAutomaticUTCOffset (default true): estimates the current broker offset using the live server and PC-derived UTC clocks. Keep the PC clock accurate.
- InpManualServerUTCOffsetMinutes (default 120): set the verified current broker offset in minutes when automatic detection is disabled.
- InpBrokerFollowsEuropeanDST (default true): assumes historical broker offset changes follow European daylight-saving transitions. Verify your broker's schedule; not all brokers follow this rule.

In the Strategy Tester, select broker-server time directly or disable automatic UTC offset detection and supply the correct offset for the simulated date. A fixed manual offset may require separate tests across seasonal clock changes. Historical timezone conversion is not independently verified against broker records.

## Troubleshooting and limitations

If levels do not appear:

- Check whether the session has finished and is enabled.
- Check whether complete M5 history is available for the entire session. Increase InpMaxCandles if necessary.
- Verify session times, timezone and broker offset settings.
- Enable InpShowStatus and inspect the Experts tab for clock or input errors.

Incomplete ranges, missing M5 candles and sessions starting on Saturday or Sunday are excluded. Session windows may cross midnight, but their start day determines weekend eligibility. Ambiguous or nonexistent Berlin times during daylight-saving transitions are rejected. Historical levels depend on the available broker data and configured lookback.

Removing the indicator removes its associated chart objects.

## License

MIT. See the [repository license](../../LICENSE).

Author: Enrique Briceno.
