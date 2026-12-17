# Daily Trading Limits — v1.03

A native MetaTrader 5 indicator by Enrique Briceno for FTMO intraday USD/EUR accounts. It reminds traders to stop opening trades when their personal daily limits are reached.

## Alerts

- **DeepSkyBlue:** STOP TRADING — CONGRATS! YOU REACHED YOUR GOAL.
- **Red:** STOP TRADING — BETTER LUCK TOMORROW. YOU REACHED YOUR LIMIT.

Both chart panels use bold black text and an OK button. The loss alert takes priority if both conditions are met. An optional sound and standard MT5 alert are available.

## Installation

1. Download [Daily Trading Limits.mq5](Daily%20Trading%20Limits.mq5).
2. In MT5 choose **File > Open Data Folder** and copy the source to **MQL5/Indicators**.
3. Open it in MetaEditor and compile with F7.
4. Refresh Navigator, attach the indicator to a chart on a connected FTMO demo account, and configure Inputs.

## Inputs

| Input | Default | Description |
|---|---:|---|
| InpDailyProfitTarget | 500 | Realized daily profit target in account currency. |
| InpDailyLossLimit | 250 | Positive amount representing the daily loss threshold, in account currency. |
| InpMaxStopLosses | 4 | Maximum qualifying losing positions per day. |
| InpStopLossThresholdEUR | 100 | Minimum net loss in EUR for a completed position to count. |
| InpResetPopup | 0 | Increase to re-arm an acknowledged popup; does not reset P/L or loss counts. |
| InpPlaySound | true | Play alert.wav on a new trigger. |
| InpNativeAlert | false | Also display the standard MT5 Alert window. |

Monetary inputs are personal settings, not official FTMO limits. Set them separately as appropriate for the account size and currency; the defaults are not automatically scaled when switching accounts.

## Daily behaviour

The indicator monitors account-wide trading cashflows, including commissions, swap and fees. The profit target uses the realized daily peak. The loss threshold uses historical realized losses and current daily equity P/L (including floating P/L). Qualifying losses are counted on full position closure, not on individual partial exits, regardless of daily P/L. USD losses are converted to EUR using historical broker FX data for the loss count.

The alert state is stored locally in the terminal for each account, server and Prague/Berlin date, and resets at midnight. Clicking OK dismisses the notification but does not erase the reached limit. Increasing the reset input re-arms an acknowledged popup for the active account and day. Switching accounts loads their own saved alert state.

Native MT5 trade-history arrows, connecting lines and trade-level overlays are hidden on the attached chart at initialization. Actual positions, orders and unrelated indicator objects are not modified.

## Limitations

This indicator provides alerts only. It cannot block or close trades or guarantee compliance with FTMO limits. It requires a connected FTMO USD/EUR account, a compatible server clock and reliable history. Missing FX data, netting reversals or incomplete position history may prevent accurate loss counting; consult the Experts log. Floating loss events during disconnection cannot be reconstructed. Chart visibility settings may be restored manually in MT5.

The source is not independently compiled or tested in MetaTrader 5 here. Validate on a demo account before relying on the alerts.

## Version history

- **1.03:** Hide native chart trade-history and trade-level overlays.
- **1.02:** Change the profit popup background to DeepSkyBlue.
- **1.01:** Change the profit popup background to green.
- **1.00:** Initial release with configurable daily limits and account-specific alert state.

## License

MIT. See [LICENSE](../../LICENSE).
