# Time to Close

**Version 1.04** — MetaTrader 5 custom indicator by Enrique Briceno.

Time to Close shows the time remaining until the **current candle's scheduled close**, in minutes and seconds (for example, `00:09`). The countdown appears next to the latest candle and follows it as the chart changes.

This is a visual indicator only. It **does not place, close, or manage trades**.

## Features

- Displays a live `MM:SS` countdown, refreshed once per second using an MT5 timer, including between incoming ticks.
- Works on the current chart's symbol and timeframe (with special handling for monthly candles).
- Places the countdown to the **right** or **left** of the current candle, or automatically tries the other side when necessary.
- Can align the countdown with the current candle's last price, high, low, or midpoint.
- Lets users change the font, size, color, distance from the candle, and vertical offset.
- Repositions when the chart is resized, scrolled, or zoomed.
- Avoids overlapping existing chart text labels where possible; hides the countdown if it cannot find a safe position.
- Removes its own older `TimeToClose_` labels when the indicator starts or is removed, helping prevent duplicates after template reloads.

## Installation

1. Download [Time to Close.mq5](Time%20to%20Close.mq5) from this folder (open the file and select **Raw**, then save it).
2. In MetaTrader 5 desktop, choose **File > Open Data Folder**.
3. Put the `.mq5` file in **MQL5/Indicators**.
4. Open the file in **MetaEditor 5** and press **F7** to compile. Confirm that MetaEditor reports no compilation errors.
5. Return to MT5. In **Navigator > Indicators**, refresh the list if necessary.
6. Drag **Time to Close** onto a chart and adjust the **Inputs** tab as desired.

The compiled `.ex5` file is created locally by MetaEditor. The repository provides the source code, not a precompiled executable.

## Default inputs

| Input | Default | Description |
| --- | --- | --- |
| `InpFontName` | `Arial` | Countdown font |
| `InpFontSize` | `10` | Font size, in points |
| `InpFontColor` | `clrBlack` | Countdown text color |
| `InpSide` | `TTC_SIDE_RIGHT` | Right of the current candle; `TTC_SIDE_LEFT` and `TTC_SIDE_AUTO` are also available |
| `InpLocation` | `TTC_AT_CLOSE` | Align with current close; options: above high, below low, or candle midpoint |
| `InpRightDistanceMM` | `5.0` | Approximate horizontal gap from the candle, in millimeters |
| `InpVerticalOffsetPx` | `0` | Extra vertical offset, in pixels |
| `InpEnableRightShift` | `true` | Automatically reserve chart space on the right when `InpSide` is set to Right |

## How to use

Attach the indicator to any chart. A timer appears near the current candle and counts down toward the next scheduled candle boundary.

- **To show the timer on the left:** Set **Horizontal side** to `TTC_SIDE_LEFT`.
- **To prefer the right but permit a fallback:** Choose `TTC_SIDE_AUTO`.
- **To move it above or below the candle:** Change **Vertical position**.
- **To adjust its appearance:** Change the font, font size, or color in the Inputs tab.

The timer uses the broker's trade-server clock (`TimeTradeServer()`, with `TimeCurrent()` as a fallback), not the PC's local timezone. It is not a Berlin-time session countdown.

## Right-side spacing (important in v1.04)

By default, `InpEnableRightShift = true` **enables MT5's chart shift and increases the right-hand margin if the indicator estimates that more room is needed**. This may leave more white space between the latest candle and the price scale than you prefer.

- To preserve the confirmed v1.04 behavior, **leave this setting enabled**.
- To manage the chart margin yourself, set `InpEnableRightShift = false`. In that case the indicator no longer increases the margin, and the countdown can disappear when there is insufficient space.
- The indicator does **not** automatically restore the chart's previous shift setting when removed. You can adjust the chart shift manually afterward.

There is deliberately no promise that the countdown will remain visible when the right margin is too narrow.

## Limitations and troubleshooting

- **Timer not visible:** Check the selected side, chart space, zoom, text color, and whether other text labels occupy the intended position. Try Automatic or Left.
- **Countdown displays `00:00`:** The scheduled close time has passed but the latest chart bar has not advanced. This can happen when ticks are delayed or the market is closed.
- **Countdown seems inaccurate:** Confirm the broker clock and available candle history. The calculation uses the current bar's opening timestamp plus the timeframe duration; monthly bars use the first day of the following month.
- **Old labels after loading templates:** v1.04 cleans up objects whose names begin with `TimeToClose_`. Save a cleaned chart template to avoid restoring earlier versions' objects.
- **Multiple copies on one chart:** Not recommended. Instances share one chart-object name (`TimeToClose_Countdown`) and may interfere with one another.
- **Other indicators:** Time to Close does not intentionally delete or alter Profit & Trades labels or objects belonging to other indicators.

The indicator has **not been independently compiled or backtested by this repository documentation**. Compile the source and verify its appearance in your own MT5 installation.

## License

MIT. See the [repository license](../../LICENSE).

**Author:** Enrique Briceno  
**Copyright:** © 2026 Enrique Briceno
