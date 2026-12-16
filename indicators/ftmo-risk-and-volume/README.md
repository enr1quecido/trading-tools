# FTMO Risk & Volume

A native MetaTrader 5 chart indicator by Enrique Briceno. Version 1.08 displays estimated maximum position sizes for four configurable DAX stop-loss distances, updated every second. It does not open, modify or close trades.

## Requirements

- MetaTrader 5 desktop and MetaEditor.
- GER40.cash on an FTMO 2-Step USD or EUR account, with a verified initial account size.
- Reliable broker contract specifications, quotes and account history.

## Installation

1. Download [FTMO Risk & Volume.mq5](FTMO%20Risk%20%26%20Volume.mq5).
2. In MT5, select **File > Open Data Folder** and copy the file to **MQL5/Indicators**.
3. Open the source in MetaEditor and compile with F7.
4. Refresh Navigator and attach the indicator to a GER40.cash chart. Check the phase and inputs before use.

## Account setup (once per account)

1. Connect to the intended FTMO account with no open positions or pending orders.
2. In the indicator Inputs, enter the current account number in **Save settings for account login**.
3. Set **Initial account size** to the original funded amount in the account currency (e.g. 10,000 EUR or 100,000 USD), not the current balance. Set the phase and risk inputs.
4. Click OK and verify the displayed volumes. Reopen Inputs, set **Save settings for account login** back to 0 and click OK.
5. Repeat for each account. The indicator then loads the saved profile for the active account and keeps each account's daily risk state separate.

Risk profile changes may be blocked while a daily plan exists to prevent an intraday reset. The account currency and live balance are detected automatically; the original size and phase must be configured correctly.

## Default inputs

| Input | Default |
|---|---|
| Label position | Bottom left |
| Stop Loss 1–4 (DAX index points) | 15, 20, 25, 30 |
| Save settings for account login | 0 (load saved profile) |
| Initial account size | 100,000 (account currency) |
| Safety reserve | 0.50% of initial size |
| FTMO phase | Challenge (Verification and Funded also available) |
| Planned daily trades | 4 |
| Maximum daily Stop Losses | 4 |
| Stop Loss threshold | EUR 100 |
| Match spreadsheet volume rounding | Yes (round down to 0.10 lots, respecting broker steps) |
| Commission and fees (account currency/lot) | 0.00 |
| Extra adverse execution distance (DAX points) | 0.0 |

A DAX point means a price change of 1.00, not an internal MT5 point.

## Risk model

The personal daily risk caps are 2% (Challenge), 1.5% (Verification) and 1% (Funded) of the original account size. The model reduces risk progressively as the remaining total loss allowance falls and near evaluation profit targets. It uses a configurable safety reserve (default 0.50%), a total equity floor of 90% of initial size and a daily loss allowance of 5% of initial size for the specified 2-Step model. For example, the default reserve is EUR 50 on a EUR 10K account and USD 500 on a USD 100K account. All monetary limits scale in the account currency.

The indicator preserves the daily risk budget, accounts for trading losses, uses broker-based estimates and checks available margin. By default, a closed net loss greater than EUR 100 counts towards the four-loss limit (both inputs are configurable); smaller losses still consume the monetary allowance. The planned trade count determines the per-entry budget. It is not a hard cap on all trades.

## Limitations

This is a read-only sizing aid, not a guarantee of execution, risk or FTMO compliance. Native indicator calculations estimate profit and margin using broker specifications; actual conversion rates, fees, slippage and gaps may change realized losses. The default slippage and fee allowances are zero: configure them for your broker and execution conditions. The indicator can display warnings or NO TRADE when information or risk allowance is insufficient. Verify the FTMO phase, limits and Account MetriX independently. Validate calculations on a demo account before relying on them.

## Version history

- **1.08:** Added account-specific saved profiles, USD/EUR support, configurable initial account size and percentage safety reserve. Preserves independent daily risk budgets and four SL rows.
- **1.07:** Added 15-point row (four configurable rows); default slippage allowance changed to 0.0. Preserves prior daily risk and loss-threshold controls.

## License

MIT. See the [repository license](../../LICENSE).
