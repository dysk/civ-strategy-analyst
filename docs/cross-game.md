# Cross-game analysis

What patterns hold across many games: which choices and play styles go with
winning. Design only; nothing here is built yet.

## Starting point

- `players` already holds one row per (game, civ), which is the unit of analysis.
- Existing projections already answer most per-game questions:
  `OutcomeResolver`, `OpeningStrategy`, `EarlyGame`, `PlayerTimeline`, `Religion`, ...
- Data as of 2026-12-11: 35 games, 12 completed with a winner, almost all
  quick speed on tiny or small maps, one on standard speed.
- With so few completed games, a plain win rate per feature is mostly noise.

## Architecture

### Features

A feature is a small class with a name, a kind, a family and a function
`(game, civ) → value`:

```ruby
class Features::SecondCityTurn
  extend Feature
  kind :numeric
  family :expansion

  def value(game, civ) = PlayerTimeline.for(game).cities(civ).second&.dig(:turn)
end
```

| kind | example | aggregation |
|---|---|---|
| `:categorical` | opening branch, pantheon | group by value, n and wins per group |
| `:set` | beliefs, wonders, gap fillers | like categorical, a civ lands in several groups |
| `:numeric` | second city turn, cities at T100 | winners vs the rest, correlation with final rank |

- Features compose existing projections and compute nothing new themselves.
- Turns are normalised to standard speed through `GameSpeed`.
- Adding a dimension means one class and one test. Aggregation and UI read
  only `kind`, so they never change.

### Materialisation

- `players.facts` (jsonb) holds the whole catalogue's output for that civ.
- Import fills it. A rake task backfills existing games.
- `facts_version` marks which rows need recomputing after the catalogue changes.
- Computing on the fly is too slow, because one game costs about 1s of
  projections (`docs/projection-performance.md`).

### Aggregation

- Classes in `app/cross_game/` group `players.facts` by one feature.
- Each returns counts (`n`, `wins`), not only percentages, plus a Wilson
  interval and a "too little data" flag when n < 5.
- Filters cover human/AI, handicap, `lekmod_version`, map size and player count.

### UI

- One `/insights` page, generated from the feature catalogue.

### LLM

- A cross-game report reads the ranked features and says what looks
  promising and what data is missing.
- The single-game digest gets the player's own history, for example
  "opened Tradition in 5 of 7 games and lost 3 of them to an early war".
  This pays off sooner than general laws while the number of games stays small.

## Feature catalogue

| family | features | source |
|---|---|---|
| policies | opening branch, tree order, ideology and its turn, gap fillers | `OpeningStrategy`, `PlayerTimeline#policies` |
| technology | beelines (target tech and speed), techs at T100 | `ResearchBeelines`, `PlayerTimeline#techs` |
| wonders | wonders built, races lost, production sunk into lost races | `WonderRaces`, `PlayerTimeline#wonders` |
| expansion | second and third city turn, cities at T50/T100, wide vs tall, compactness | `PlayerTimeline#cities`, `CityCensus`, `EmpireGeometry` |
| religion | pantheon, beliefs, founded a religion and when | `Religion`, `PlayerTimeline#religion` |
| military | wars declared and received, cities captured, loss balance, army share | `PlayerTimeline#wars`, `WarCasualties`, `OrderOfBattle` |
| diplomacy and trade | city-state alliances, trade routes, deals | `CityStateStanding`, `TradeRoutes`, `Deals` |
| context | distance to nearest neighbour, coastal start, player count, handicap | `CapitalProximity`, `players` |

The context family separates what a player chose from what the map dealt them.

## Play style

Play style is a second-order feature, computed from first-order features, never from events.

### Axes

Each axis is a 0–1 score, a percentile against the other civs in the same
game, so tiny/quick and small/standard games stay comparable.

| axis | inputs |
|---|---|
| aggression | wars declared, cities captured, share of the game's military might, units killed |
| expansion | cities at T100, founding pace |
| building | wonders built, share of production spent on buildings |
| science / culture | tech and policy pace, corrected for the per-city cost penalty from `WorldSize` |

### Labels

- Rules first, for example aggression > 0.75 means *warmonger*. Rules are
  transparent and testable.
- Clustering (k-means on the axes) waits for a few hundred rows. Today there
  are about 240 rows, and about 80 come from completed games.

### Time windows

- Axes are computed per window, before and after the early-game boundary from `EarlyGame`.
- An early rush and a late domination push are different styles.

## Statistical pitfalls

- **Binary outcome wastes data.** A game has one winner and 5–7 losers.
  Final rank or score share at T100/T200 gives every civ a signal and lets
  unfinished games count too.
- **Base rate.** In a 6-player game a random civ wins about 17% of the time.
  Compare against that, not against zero.
- **Strength confounds choice.** Strong civs found religions and build
  wonders. Control for standing at the moment of the choice, such as the
  score rank on the turn the religion was founded.
- **Bots are a different population.** In bot games policy choices are
  forced (no delayed pick), so human and AI rows stay apart by default.
- **Multiple comparisons.** With ~50 features, a few will correlate with
  winning by chance. Rank features by effect size with intervals, and treat
  the top of the list as hypotheses to check in future games.

## Rollout

1. `Feature` module, an aggregator for the three kinds, and 3–4 features from different families.
2. `players.facts` written on import, plus a backfill.
3. `/insights` page generated from the catalogue.
4. The rest of the catalogue, one family at a time.
5. Play style axes and label rules.
6. LLM report on the feature ranking.
