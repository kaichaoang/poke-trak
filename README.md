# Poke Trak

Track Pokémon TCG rips, singles, breaks and sealed products. Static site (HTML/JS) on GitHub Pages, data in Supabase.
Same Supabase project and accounts as SplitDumb, so you log in with your SplitDumb username and password.

## Tabs
- **Ripped:** what you spend on packs, breaks and services. Columns follow the "Pokemon" sheet: Set / item, Language, Type, Date, Qty, Price, Subtotal, From, Remarks, Notes / verdict.
- **Holdings:** type in your collection value (from whatever price app you use). Keeps a history, and compares it with what you've spent ripping and your sealed totals.
- **Sealed:** Set / item, Language, Type, Date, Qty, Purchase price, Sell price (blank until sold), From, Remarks, Notes / verdict.

On Sealed, **Open in Claude** asks for PriceCharting estimates in S$; Claude ends its reply with a JSON block. Tap **Paste Claude's reply**, paste it, and each product you still hold gets an estimated price now (you can also type one in by hand). Sealed and Holdings then show the estimated value against what you paid.

Type is a fixed list of Pokémon TCG product types (Booster Pack, Booster Bundle, ETB, breaks, singles…). Language is English, Japanese or Chinese. The Set / item box suggests names you've used before plus a built-in list of English and Japanese sets.

Adding or editing opens the form right in the page. Both lists export to CSV.

## Setup
1. Supabase: run `schema.sql` in the SQL editor (needs SplitDumb's `schema.sql` run first, for accounts). Safe to re-run.
2. `config.js` holds the project URL and publishable key.
3. GitHub Pages: repo → Settings → Pages → Deploy from a branch → `main` / `/ (root)`.

## Security
Tables are locked. The app only calls `poke_*` functions, which check your login token and only touch your own rows.
