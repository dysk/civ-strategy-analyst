# Decisive battles

`KeyMomentDetector#battle_scale` marks a battle `:decisive`. `ChronicleSpine`
gives a decisive battle `ANCHOR_WEIGHT`, the same weight as a border city falling.

## Rule

A battle is decisive when at least one side meets both conditions:

| Condition | Value | Constant |
|---|---|---|
| Share of its soldiers lost | at least 25% | `DECISIVE_BATTLE_SHARE` |
| Soldiers lost | at least 3 | `Battles::MIN_LOSSES` |

- The soldier count comes from `OrderOfBattle#soldiers_at`, on the turn before the battle.
- Civilians count on neither side of the share, and scouts count as soldiers.
- A side with no soldiers on record takes no part in the judgment.
- A battle with no qualifying side is texture. It appears without the decisive mark.
- Only deaths with a recorded killer make up a battle.

## Sample

- 20 battles from 5 unique real games: 7 from Chile vs Vietnam Pangaea, 5 from Babylon domination, 5 from India diplo, 3 from Arabia test and none from Czechia 6p test.
- Arabia test was measured on a reconciled copy. The imported game is unreconciled, so its battles page is empty.
- The sample excludes duplicate imports and the synthetic game.
- All five games run at quick speed and have one human player.
- The hardest-hit side's army has a median of 16 soldiers and a 75th percentile of 17.

## Candidate thresholds

| Share | Share alone (of 20) | Even split (of 20) | With the 3-loss condition (of 20) | Largest army where 3 losses qualify |
|---|---|---|---|---|
| 15% | 15 | 11 | 12 | 20 |
| 20% | 12 | 7 | 10 | 15 |
| 25% | 12 | 6 | 10 | 12 |
| 30% | 11 | 4 | 9 | 10 |
| 40% | 7 | 0 | 5 | 7 |

The even-split column halves each battle's share. It is a rough simulation of equal armies trading losses evenly, not a measurement.

## Why 25%

- The threshold falls in a gap. Among battles where a side lost at least 3 soldiers, the hardest-hit such side lost 19% or less, or 27% or more.
- Any value between 20% and 26% marks the same 10 battles.
- A lower share lets the smallest possible battle qualify too easily. Three losses from the median army are 19%.
- A higher share costs more in even fights. Games between humans spread losses more evenly than games against bots, and `battle_scale` reads only the hardest-hit side. Twelve losses from an army of 20 are 60%, but six losses on each of two such armies are 30%.

## Why 3 losses

Small armies produce large shares from a few deaths. Without this condition, two city-states count as broken at Trieste and Mysuru after losing 2 of 3 soldiers. The condition uses the same floor that makes a cluster a battle at all.

## Why a separate constant

`MILITARY_MIGHT_SWING_THRESHOLD` (15%) detects swings in army power, a different measure. Tuning battles against it would also move `army_power_collapse` and `army_power_surge`.

## Known limits

- **No games between humans:** the sample has none, and bot-only battles do not stand in for them. Bot-only battles put 74% of the dead on one side on average, against 88% in battles with the human player.
- **Quick speed only:** no other speed has been measured. The 6-turn battle window is the same at every speed, because game speed leaves combat and movement alone.
- **City-states:** their garrisons barely reach the ledger, so entries such as 2 of 3 are unreliable.
- **Reinforcements:** the share compares the whole battle's losses with the opening army, so a long battle can exceed 100%. None in the sample does.

## When to revisit

- A log of a game between humans arrives.
- A standard-speed game with real wars arrives.
