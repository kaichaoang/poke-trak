# Poke Trak

Track Pokémon TCG rips, singles, breaks and sealed products. Static site (HTML/JS) on GitHub Pages, data in Supabase.
Same Supabase project and accounts as SplitDumb, so you log in with your SplitDumb username and password.

## Tabs
- **Dashboard** (opens first): estimated P&L = what everything is worth now (your cards & slabs value + sealed you still hold, at Claude's estimate or what you paid) + money back from sales − everything you've spent (ripping, sealed, singles, grading, trade top-ups). Type in your cards & slabs value from whatever price app you use; it keeps a history. Quick buttons record a sale or trade.
- **Ripped:** what you spend on packs, breaks and services. Columns follow the "Pokemon" sheet: Set / item, Type, Language, Date, Qty, Price, Subtotal, From, Remarks, Notes / verdict.
- **Singles:** cards & slabs you bought, sold, traded or sent for grading. Trades record what you got, what you gave, and any cash top-up either way.
- **Sealed:** Set / item, Type, Language, Date, Qty, Purchase price, Sell price (blank until sold; for a sealed trade, put the trade value), Est. price now, From, Remarks, Notes / verdict.

On Sealed, **Open in Claude** asks for PriceCharting estimates in S$; Claude ends its reply with a JSON block. Tap **Paste Claude's reply**, paste it, and each product you still hold gets an estimated price now (you can also type one in by hand).

Type is a fixed list of Pokémon TCG product types (Booster Pack, Booster Bundle, ETB, breaks…). Language is English, Japanese or Chinese. The set boxes suggest names you've used before plus a built-in list of English and Japanese sets.

Adding or editing opens the form right in the page. Every list exports to CSV.

## Setup
1. Supabase: run `schema.sql` in the SQL editor (needs SplitDumb's `schema.sql` run first, for accounts). Safe to re-run.
2. `config.js` holds the project URL and publishable key.
3. GitHub Pages: repo → Settings → Pages → Deploy from a branch → `main` / `/ (root)`.

## Security
Tables are locked. The app only calls `poke_*` functions, which check your login token and only touch your own rows.
