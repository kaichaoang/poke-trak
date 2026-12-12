# Poke Trak

Track Pokémon TCG rips, singles, breaks and sealed products. Static site (HTML/JS) on GitHub Pages, data in Supabase.
Same Supabase project and accounts as SplitDumb, so you log in with your SplitDumb username and password.

## Tabs
- **Holdings:** total value (your own prices) vs cost, sealed vs cards split, realised profit from sales, and every holding with a box to type its value in.
- **Rips & singles:** columns follow the "Pokemon" sheet: Item, Kind, Date, Quantity, Price, Subtotal, From, Remarks, Notes / verdict. Plus optional Your value, Status (Holding / Sold / Gone) and Sold for.
- **Sealed:** columns follow the "Sealed Product" sheet: Item, Kind, Date, Quantity, Price, Subtotal, From, Remarks, Notes / verdict. Plus Your value each, Status (Holding / Opened / Sold) and Sold for.

Values are never fetched automatically: type in what your price app says. Blank = not priced yet, and is left out of value and profit totals.
Both lists export to CSV.

## Setup
1. Supabase: run `schema.sql` in the SQL editor (needs SplitDumb's `schema.sql` run first, for accounts). Safe to re-run.
2. `config.js` holds the project URL and publishable key.
3. GitHub Pages: repo → Settings → Pages → Deploy from a branch → `main` / `/ (root)`.

## Security
Tables are locked. The app only calls `poke_*` functions, which check your login token and only touch your own rows.
