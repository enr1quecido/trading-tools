# FTMO Risk & Volume

A native MetaTrader 5 chart indicator by Enrique Briceno. Version 1.07 displays estimated maximum position sizes for four configurable DAX stop-loss distances, updated every second. It does not open, modify or close trades.

## Requirements

- MetaTrader 5 desktop and MetaEditor.
- GER40.cash on an FTMO 2-Step USD 100,000 account.
- Reliable broker contract specifications, quotes and account history.

## Installation

1. Download [FTMO Risk & Volume.mq5](FTMO%20Risk%20%26%20Volume.mq5).
2. In MT5, select **File > Open Data Folder** and copy the file to **MQL5/Indicators**.
3. Open the source in MetaEditor and compile with F7.
4. Refresh Navigator and attach the indicator to a GER40.cash chart. Check the phase and inputs before use.

## Default inputs

| Input | Default |
|---|---|
| Label position | Bottom left |
| Stop Loss 1–4 (DAX index points) | 15, 20, 25, 30 |
| FTMO phase | Challenge (Verification and Funded also available) |
| Planned daily trades | 4 |
| Maximum daily Stop Losses | 4 |
| Stop Loss threshold | EUR 100 |
| Match spreadsheet volume rounding | Yes (round down to 0.10 lots, respecting broker steps) |
| Commission and fees (USD/lot) | 0.00 |
| Extra adverse execution distance (DAX points) | 0.0 |

A DAX point means a price change of 1.00, not an internal MT5 point.

## Risk model

The personal daily risk caps are USD 2,000 (Challenge), USD 1,500 (Verification) and USD 1,000 (Funded). The model reduces risk progressively as the remaining total loss allowance falls and near evaluation profit targets. It uses a USD 500 reserve, a USD 90,000 total equity floor and a USD 5,000 official daily loss allowance for the specified account model.

The indicator preserves the daily risk budget, accounts for trading losses, uses broker-based estimates and checks available margin. A closed net loss greater than EUR 100 counts towards the four-loss limit; smaller losses still consume the monetary allowance. The planned trade count determines the per-entry budget. It is not a hard cap on all trades.

## Limitations

This is a read-only sizing aid, not a guarantee of execution, risk or FTMO compliance. Native indicator calculations estimate profit and margin using broker specifications; actual conversion rates, fees, slippage and gaps may change realized losses. The default slippage and fee allowances are zero: configure them for your broker and execution conditions. The indicator can display warnings or NO TRADE when information or risk allowance is insufficient. Verify the FTMO phase, limits and Account MetriX independently. Validate calculations on a demo account before relying on them.

## Version history

- **1.07:** Added 15-point row (four configurable rows); default slippage allowance changed to 0.0. Preserves prior daily risk and loss-threshold controls.

## License

MIT. See the [repository license](../../LICENSE).
