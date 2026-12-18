# Chronicle illustrations

Pictures for the heaviest moments of a chronicle, drawn with Cloudflare
Workers AI.

## How to illustrate a chronicle

1. Set `CLOUDFLARE_ACCOUNT_ID` and `CLOUDFLARE_API_TOKEN` (see
   [Credentials](#credentials)).
2. Write the chronicle. The prompt asks for illustration markers:
   ```sh
   bin/civ chronicle GAME_ID [--lang en|pl]
   ```
3. Draw its images, using the chronicle id from `/games/GAME_ID/chronicles`:
   ```sh
   bin/civ illustrate CHRONICLE_ID [--model MODEL] [--dir DIR]
   ```
4. Open the chronicle page. Each drawn image stands where its marker was.

- Run `civ illustrate` again to redraw; it overwrites the files.
- A failed image is reported on stderr and skipped; the command exits 1, and
  a rerun draws the whole set again.
- A chronicle written before the prompt asked for markers has none;
  `civ illustrate` says so and draws nothing.

## Credentials

| Variable | Where to find it |
|---|---|
| `CLOUDFLARE_ACCOUNT_ID` | Cloudflare dashboard, account home, right column |
| `CLOUDFLARE_API_TOKEN` | My Profile → API Tokens, permission *Workers AI: Read* |

- The free plan allows 10,000 neurons a day and blocks past that, even with
  a card on file. One Lucid chronicle needs more; use Workers Paid.
- The free limit is not checked per call, so a quick burst can overshoot it
  before the 429s start.

## Models

| Model | `--model` | Neurons per image | Notes |
|---|---|---|---|
| Lucid Origin (default) | `@cf/leonardo/lucid-origin` | ~4,200 | 1120x1120, 20 steps; better composition and period detail |
| FLUX.1 schnell | `@cf/black-forest-labs/flux-1-schnell` | ~350 | 1024x1024, 4 steps; cheap, more generic |

- Measured 2026-12-18 on four-image chronicles; the pricing page
  underestimates both several times over.
- A chronicle is drawn once in months, so quality beats cost.
- Both answer JSON with a base64 JPEG in `result.image`.
- Not supported: Phoenix 1.0 (raw JPEG response), FLUX.2 dev (multipart
  input), SDXL variants (beta, raw PNG).

## Flow

1. `ChronicleGame` writes markers into the chronicle text.
2. `IllustrateChronicle` reads them with `ChronicleIllustrations`, asks
   `ImageClient` for one image per marker and writes
   `<illustrations_dir>/<chronicle_id>/<index>.jpg`.
3. `chronicles#show` swaps each marker for its image via
   `ChroniclesHelper#chronicle_with_illustrations`, or drops it when the image
   is not drawn. `ChroniclesController#illustration` serves the file.

Illustrating is a separate step, so a Cloudflare failure never costs the
chronicle and images can be redrawn without paying for the text again.

## Marker

One line on its own, after the passage it illustrates:

```
[[illustration era=ERA_MEDIEVAL: archers on the walls of a burning city at dusk, siege towers in the smoke]]
```

- At most 4, only for the entries with the highest `weight`.
- `era=` copies the entry's era and is left out when the entry has none.
- Scene in English whatever the chronicle language.
- Double square brackets survive `escape_html` in `render_markdown`; an HTML
  comment would not.

## Writing scenes the painter can draw

Rules in the "Illustrations" section of `app/prompts/chronicle_game.md`, each
learned from a drawn chronicle:

| Painter's failure | Rule |
|---|---|
| False letters on placards, plates, posters, vehicles | no things that carry writing in life; show the act without the object |
| "no text" drawn as text | no negatives in the scene |
| "broken spire" drawn whole | show damage by what it leaves: rubble, roofless walls, charred beams |
| "armoured cars" drawn as motor cars | give machines two or three visible traits |
| "landship" drawn as a tank with a ship's mast | no unit names from the rules; name the real machine with its year |
| A bare "tank" drawn as one from a later war | real machines, weapons and periods allowed in the scene only |

## Style per era

A suffix appended in code, so the images of one era stay consistent.

| Era key | Style suffix |
|---|---|
| none, ERA_CLASSICAL | ancient fresco, mosaic, muted earth pigments |
| ERA_MEDIEVAL | gothic panel painting, tempera, gold leaf, flat perspective |
| ERA_RENAISSANCE, unknown key | oil painting, chiaroscuro |
| ERA_INDUSTRIAL | engraving, lithograph, cross-hatching |
| ERA_MODERN, ERA_POSTMODERN, ERA_FUTURE | archival photograph, film grain, muted tones |

- The log never records `ERA_ANCIENT`, because every civ starts there, so an
  entry before the first era lead has no era.
- A style that implies text (manuscript, poster) invites false letters.

## Storage

- `config.x.illustrations_dir`, default `storage/illustrations`, ignored by
  git.
- Tests draw into `tmp/illustrations-<worker>`, since parallel workers can
  hand out the same chronicle id.
- No table and no Active Storage; the marker index ties a file to its place
  in the text.

## Open questions

- Do 4 images per chronicle feel right, or should it follow the number of
  heavy entries?
- The limit of 4 lives only in the prompt; nothing in code enforces it.
