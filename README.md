# Poke Trak

Track Pokémon TCG rips, singles, breaks and sealed products. Static site (HTML/JS) on GitHub Pages, data in Supabase.
Same Supabase project and accounts as SplitDumb, so you log in with your SplitDumb username and password.

## Tabs
- **Dashboard** (opens first): est. P&L = (ripped & singles est. value + sealed est. value) − (ripped cost + singles cost + sealed cost). Type in the ripped & singles value from your price app; it keeps a history. Sealed you still hold uses Claude's estimate (else cost); sold sealed counts at its sold price, and cash from card sales is added to the ripped & singles value.
- **Ripped:** what you spend on packs, breaks and services. Columns follow the "Pokemon" sheet: Set / item, Type, Language, Date, Qty, Cost price (each), Subtotal, From, Remarks, Notes / verdict.
- **Singles:** cards & slabs you bought, sold, traded or sent for grading. Each entry has a cost price (each). Trades record what you got, what you gave, and any cash top-up either way.
- **Sealed:** Set / item, Type, Language, Date, Qty, Cost price (each), Sold price (each) (blank until sold; for a sealed trade, put the trade value), Est. price now, From, Remarks, Notes / verdict.

On Sealed, **Open in Claude** asks for PriceCharting estimates in S$; Claude ends its reply with a JSON block. Tap **Paste Claude's reply**, paste it, and each product you still hold gets an estimated price now (you can also type one in by hand).

Type is a fixed list of Pokémon TCG product types (Booster Pack, Booster Bundle, ETB, breaks…). Language is English, Japanese or Chinese. The set boxes suggest names you've used before plus a built-in list of English and Japanese sets.

Adding or editing opens the form right in the page. Every list exports to CSV.

## Setup
1. Supabase: run `schema.sql` in the SQL editor (needs SplitDumb's `schema.sql` run first, for accounts). Safe to re-run.
2. `config.js` holds the project URL and publishable key.
3. GitHub Pages: repo → Settings → Pages → Deploy from a branch → `main` / `/ (root)`.

## Security
Tables are locked. The app only calls `poke_*` functions, which check your login token and only touch your own rows.
