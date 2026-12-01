# Credits: GZreader's ornament packs

The bookshelf ornaments in these packs (tools/gzreader/make_ornament_packs.py). Each ornament's picture is in greys with transparency; its `tile` is its colour picture.

## Photorealistic ornaments (`ornament-photo-*`)

Renders of objects from [Poly Haven](https://polyhaven.com) (its own preview
pictures of its 3D models), in greys with transparency. Poly Haven's assets
are CC0: free for any purpose, no credit required (https://polyhaven.com/license).
Credit is given gladly; the file names keep Poly Haven's:

| File | Poly Haven model | Authors |
|---|---|---|
| `potted-plant-01` | potted_plant_01 | Rico Cilliers |
| `potted-plant-02` | potted_plant_02 | Rico Cilliers |
| `potted-plant-04` | potted_plant_04 | James Ray Cock |
| `concrete-cat-statue` | concrete_cat_statue | Rico Cilliers, Riley Queen |
| `marble-bust-01` | marble_bust_01 | Rico Cilliers |
| `horse-statue-01` | horse_statue_01 | Rico Cilliers |
| `lantern-01` | Lantern_01 | Rajil Jose Macatangay |
| `alarm-clock-01` | alarm_clock_01 | Yann Kervran, James Ray Cock |
| `mantel-clock-01` | mantel_clock_01 | Yann Kervran, Rico Cilliers |
| `antique-ceramic-vase-01` | antique_ceramic_vase_01 | James Ray Cock |
| `brass-vase-01` | brass_vase_01 | Rico Cilliers |
| `wooden-candlestick` | wooden_candlestick | Josh Dean |
| `dutch-ship-medium` | dutch_ship_medium | James Ray Cock, Rico Cilliers, Nicolò Zubbini |
| `vintage-binocular` | vintage_binocular | Luke |
| `lambis-shell` | lambis_shell | Kuutti Siitonen |
| `jug-01` | jug_01 | Kuutti Siitonen |

### Levelled

Eight ornaments (seven of Poly Haven's and the owner's pumpkin) are turned
from their source pictures so their base sits level on the shelf (grey and
colour alike, then cropped): `alarm-clock-01`
5.5° clockwise, `dutch-ship-medium` 5°, `mantel-clock-01` 6°,
`vintage-binocular` 9°, `pumpkin` 3°, `horse-statue-01` 2°; `jug-01` 3°
and `lambis-shell` 6° anticlockwise. `tools/gzreader/tests/ornament_level_test.py`
checks that the ones with a flat base stand level.

## Pictures supplied by the owner

`ornament-photo-christmas-tree.png`, `ornament-photo-pumpkin.png` and
`ornament-photo-tabby-cat.png` were supplied by the owner of this repository
(2026-11-11) and cut out and turned to greys for GZreader. Where they come
from and their licences are **not recorded here**: add the source and
licence of each, or replace the picture, before relying on them being free
to redistribute.

## Colour versions (each ornament's `tile`)

For colour screens (the Kindle Colorsoft and Scribe Colorsoft), each
ornament has a colour picture (its `tile`), with the same
sources and licences as above:

- the 16 Poly Haven ornaments: the colours of Poly Haven's own preview
  pictures (CC0), put onto the grey pictures here;
- the three supplied by the owner: the colours of the pictures as he
  supplied them. Their source and licences are **not recorded**, as above.
