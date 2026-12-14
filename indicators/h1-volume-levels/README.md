# H1 Volume Levels

Version 1.34 — MetaTrader 5 indicator by Enrique Briceno.

Displays up to three price levels taken from **completed H1 candles** at configurable closing times. Each level uses the candle's **high when bullish** or **low when bearish**, with an editable text label. The indicator works on charts of any timeframe and does **not** execute or manage trades.

Despite its name, **H1 Volume Levels measures price levels, not trading volume**.

## How it works

- **Bullish H1 candle** (close > open): draws a line at the candle's **high**, including the wick.
- **Bearish H1 candle** (close < open): draws a line at the candle's **low**, including the wick.
- **Doji** (close = open): draws no line for that candle.
- Defaults to H1 candles **closing** at 08:00, 09:00 and 10:00 **Berlin time**. For example, the 08:00 level uses the H1 candle that opened at 07:00.
- Uses **H1 price data** regardless of the timeframe displayed on the chart.
- Once the relevant H1 candle has closed and is confirmed, draws its level retrospectively from the **first real chart bar of that broker day** to just before the next **broker midnight**. The level is **not known at the beginning of the day**.
- Places each label near the **first visible chart bar of the selected broker day**, with one visible bar of right padding when available. Labels appear **below** their lines, move with the chart as you scroll or zoom, and never cross into the previous broker day.
- Shows the currently selected broker day rather than drawing levels for many days simultaneously. The default `VISIBLE_CHART_DAY` follows the chart day being viewed; `BROKER_TODAY` uses the current broker-server date.
- Removes its chart objects when the indicator is detached.

The lines are visual references, **not signals to enter a trade**.

## Default inputs

### Time settings

| Input | Default | Description |
| --- | --- | --- |
| `DayMode` | `VISIBLE_CHART_DAY` | Show the broker day currently in view. Alternative: `BROKER_TODAY`. |
| `TimeReference` | `LEVEL_BERLIN_TIME` | Interpret the closing hours in Berlin time (CET/CEST). Alternative: `LEVEL_BROKER_TIME`. |
| `BrokerUTCOffsetMode` | `OFFSET_AUTO_LIVE` | Detect the broker UTC offset from the live server and PC clock. Alternative: `OFFSET_MANUAL`. |
| `BrokerWinterUTCOffsetHours` | 2 | Winter broker UTC offset, used in manual mode. |
| `BrokerSummerUTCOffsetHours` | 3 | Summer broker UTC offset, used in manual mode. |
| `BrokerUsesEuropeanDST` | `true` | Assume broker offset changes follow European DST dates. |

### H1 levels

| Level | Closing hour | Label | Color | Style |
| --- | ---: | --- | --- | --- |
| 1 | `FirstCloseHour = 8` | `Vol 8 AM` | Magenta | Dot |
| 2 | `SecondCloseHour = 9` | `Vol 9 AM` | Magenta | Dot |
| 3 | `ThirdCloseHour = 10` | `Vol 10 AM` | Magenta | Dot |

Each level has editable `*CloseHour`, `*LevelText`, `*LineColor` and `*LineStyle` inputs. All three closing hours must be **distinct** and between **1 and 23**.

### Appearance

| Input | Default | Description |
| --- | --- | --- |
| `ShowLevelText` | `true` | Show/hide all labels. Set an individual label's text to an empty string to hide that caption. |
| `TextFontSize` | 9 | Label text size. |
| `LineWidth` | 1 | Line width. Non-solid styles use width 1 in MT5. |

## Installation

1. Download [H1 Volume Levels.mq5](H1%20Volume%20Levels.mq5).
2. In **MetaTrader 5**, choose **File > Open Data Folder** and copy the file to `MQL5/Indicators`.
3. Open the source in **MetaEditor** (press **F4** in MT5), then press **F7** to compile.
4. Back in MT5, refresh **Navigator > Indicators** if needed, and attach **H1 Volume Levels** to your chosen chart.
5. Adjust closing hours, labels and clock settings under the indicator's **Inputs** tab.

After upgrading, remove the old indicator from the chart (**Ctrl+I**) and attach the newly compiled version so its inputs and drawing objects refresh.

## Time zones and limitations

- The three hours refer to **H1 candle closing times**, not opening times.
- By default the hours are in **Berlin local time** (CET/CEST), not necessarily broker time. Select `LEVEL_BROKER_TIME` for direct broker-server hours.
- Live automatic broker-offset detection requires a working connection and accurate computer clock. Historical offset adjustment assumes the broker follows **European daylight-saving transitions**; some brokers use different schedules. Check placement around DST changes.
- In the **Strategy Tester**, automatic offset detection is unsupported when using Berlin time: select `OFFSET_MANUAL` and supply the correct winter/summer offsets for the historical broker data.
- A missing exact H1 candle, incomplete H1 history, absent chart bars for drawing anchors, or an unverified clock can prevent a level from appearing. Labels are shown only when part of their selected broker day is visible. The indicator does not substitute a different candle.
- Lines may be drawn back to the start of the broker day **only after** the selected H1 candle has closed. Do not interpret that retrospective drawing as an earlier signal.
- The indicator does not calculate trading volume, place orders, or manage positions.

## License

Copyright (c) 2026 Enrique Briceno. MIT — see the [repository license](../../LICENSE).
