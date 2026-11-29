"""The lobby: a caravan camp on the sand outside the town's south gate, where players wait between matches.

It is not on the town plan: it has a grid of its own, 15 cells east by 10 south (8 studs a cell), and stands
where Lobby/LobbyConfig.Place says. North, towards the town wall, a paved road leaves through a gap in its
low wall and runs to the gate.

    the pads      along the north side, each under two shades: 1 v 1, 2 v 2, and one plate to duel a bot
    the well      in the middle, on brick, with the camp's goods round it
    the range     the east side is open: a counter to shoot from, target dummies out on the sand
    the board     the top players, on a wall on the west side
    the seats     divans and tea in the south-west corner
    the spawns    the south side, facing the pads

Besides the kit pieces it lists marks: places the game needs that are not pieces (Lobby/LobbyBuilder makes them).
    {"kind": "spawn", "pos": [x, y, z], "turn": t}             where a body stands
    {"kind": "pad", "mode": m, "side": "A" | "B", "pos", "size": [east, south]}   a plate to stand on
    {"kind": "sign", "mode": m, "pos"}                          where a pad's name and state are read
    {"kind": "dummy", "pos", "turn", "armor": a, "pace": p}     a target on the range
    {"kind": "board", "pos", "turn", "size": [wide, high]}      the list of top players

    python -m buildings.lobby          (from assets/)   writes out/buildings/lobby.json
"""
import json
import os

from buildings.layout import CELL, FLOOR, HERE, Layout

TITLE = "Lobby"
COLUMNS, ROWS = 15, 10
G = FLOOR - 0.05
PAVE = -0.49
STREET = ("paving_a", "paving_b", "paving_c")
BRICK = (3, 5, 6, 9)                 # the well's square: row0, column0, row1, column1
GAP = (6, 8)                         # the columns of the north side the road leaves through
RANGE = (3, 7)                       # the rows of the east side that are open to the range
ROAD = 4                             # cells of road north of the camp

# The pads: mode -> the cell of each plate, and of the sign between them. All in row 1.
PADS = {
    "duel": {"A": (1, 2), "B": (1, 4), "sign": (1, 3)},
    "pairs": {"A": (1, 6), "B": (1, 8), "sign": (1, 7)},
    "bot": {"A": (1, 11), "sign": (1, 11)},
}
PLATE = 6.4


def placements():
    lay = Layout()
    marks = []

    def mark(kind, x, y, z=0.0, **more):
        marks.append({"kind": kind, "pos": [round(x, 3), round(y, 3), round(z, 3)], **more})

    # ---------------------------------------------------------------- the ground, and the road to the gate
    def pave(r, c):
        mix = r * 7919 + c * 104729
        brick = BRICK[0] <= r <= BRICK[2] and BRICK[1] <= c <= BRICK[3]
        lay.at("paving_bricks" if brick else STREET[mix % 3], r, c, PAVE, (mix // 7 % 4) * 90)

    for r in range(ROWS):
        for c in range(COLUMNS):
            pave(r, c)
    for r in range(-ROAD, 0):
        for c in range(GAP[0], GAP[1] + 1):
            pave(r, c)

    # ---------------------------------------------------------------- the low wall round the camp
    for c in range(COLUMNS):
        if not GAP[0] <= c <= GAP[1]:
            lay.edge("parapet_crenel", 0, c, "N")
        lay.edge("parapet_crenel", ROWS - 1, c, "S")
    for r in range(ROWS):
        if r not in (4, 5):                                   # the board's wall stands there
            lay.edge("parapet_crenel", r, 0, "W")
        if not RANGE[0] <= r <= RANGE[1]:
            lay.edge("parapet_crenel", r, COLUMNS - 1, "E")
    for x, y in ((0, 0), (COLUMNS, 0), (0, ROWS), (COLUMNS, ROWS)):
        lay.put("parapet_corner", x * CELL, -y * CELL)
    for c in (GAP[0], GAP[1] + 1):                            # gate posts where the road leaves
        lay.put("pillar", c * CELL, 0)
        lay.put("lantern_wall", c * CELL, -1.4, 8.6, 180)
    for r in (RANGE[0], RANGE[1] + 1):                        # and where the range opens
        lay.put("pillar", COLUMNS * CELL, -r * CELL)

    # ---------------------------------------------------------------- the pads
    for mode, cells in PADS.items():
        for side in ("A", "B"):
            if side not in cells:
                continue
            r, c = cells[side]
            x, y = lay.centre(r, c)
            lay.at("pergola", r, c, G)
            lay.at("rug", r, c, G, 90)
            lay.at("lantern", r, c, 8.3, 0, dx=0, dy=3.2)
            mark("pad", x, y, 0.05, mode=mode, side=side, size=[PLATE, PLATE])
        r, c = cells["sign"]
        x, y = lay.centre(r, c)
        mark("sign", x, y, 10.5 if mode == "bot" else 7.0, mode=mode)
    for r, c in ((1, 3), (1, 7)):                             # the colours between a pad's two plates
        lay.at("banner", r, c, 9.0, 0, dy=3.6)
        lay.at("pillar", r, c, 0, 0, dy=3.9)
    lay.at("stack_crates", 1, 12, G, 90, dx=1.0)              # the bot's side: what it guards
    lay.at("barrel", 1, 13, G, 0, dx=-1.5, dy=1.5)
    lay.at("banner", 1, 11, 9.0, 0, dy=3.6)
    lay.at("pillar", 1, 10, 0, 0, dx=3.9, dy=3.9)

    # ---------------------------------------------------------------- the well and the camp's goods
    lay.at("well", 4, 7, G, 0, dy=-4.0)
    lay.at("cart", 3, 5, G, 20, dx=1.0)
    lay.at("sacks", 3, 9, G, -15)
    lay.at("barrel", 4, 9, G, 0, dx=2.2, dy=2.0)
    lay.at("barrel", 4, 9, G, 0, dx=-0.6, dy=2.6)
    lay.at("crate", 6, 5, G, 12, dx=-1.0)
    lay.at("crate", 6, 5, G, -8, dx=2.3, dy=1.2)
    lay.at("pot_tall", 6, 9, G, 0, dx=1.6)
    lay.at("pot_round", 6, 9, G, 0, dx=-1.4, dy=-1.2)

    # ---------------------------------------------------------------- the range: a counter, dummies on the sand
    for r in (4, 5, 6):
        lay.at("counter", r, 13, G, 90, dx=1.0)
    lay.at("awning", 5, 13, 9.2, 90, dx=-2.5)
    lay.at("stack_crates", 3, 13, G, 0, dy=1.5)
    lay.at("crate", 7, 13, G, 30, dy=-1.0)
    east = COLUMNS * CELL
    mark("dummy", east + 14, -4.5 * CELL, -0.3, turn=90, armor="none")
    mark("dummy", east + 34, -5.5 * CELL, -0.3, turn=90, armor="heavy")
    mark("dummy", east + 56, -5.0 * CELL, -0.3, turn=90, armor="heavy", pace=22)

    # ---------------------------------------------------------------- the board
    for r in (4, 5):
        lay.edge("wall2_plain", r, 0, "W")
    lay.put("corner2", 0, -4 * CELL)
    lay.put("corner2", 0, -6 * CELL)
    mark("board", 1.75, -5 * CELL, 6.4, turn=-90, size=[13.0, 8.4])
    lay.at("lantern_wall", 4, 0, 10.2, 90, dx=-2.6, dy=3.4)
    lay.at("lantern_wall", 5, 0, 10.2, 90, dx=-2.6, dy=-3.4)
    lay.at("potted_plant", 3, 0, G, 0, dx=-1.8, dy=-2.4)
    lay.at("potted_plant", 6, 0, G, 0, dx=-1.8, dy=2.4)

    # ---------------------------------------------------------------- the seats, south-west
    for r, c in ((7, 1), (7, 3)):
        lay.at("pergola", r, c, G)
        lay.at("rug", r, c, G)
        lay.at("tea_table", r, c, G)
        lay.at("lantern", r, c, 8.3)
    lay.at("divan", 8, 1, G, 180, dy=-1.6)
    lay.at("divan", 8, 3, G, 180, dy=-1.6)
    lay.at("divan", 7, 0, G, 90, dx=-1.6)
    lay.at("pot_round", 8, 2, G, 0)

    # ---------------------------------------------------------------- a stall and green in the corners
    lay.at("stall", 8, 11, G, 180, dy=-1.0)
    lay.at("sacks", 8, 12, G, 40, dx=1.5)
    lay.at("baskets", 8, 10, G, -20, dx=1.0, dy=-1.5)
    lay.at("palm_bed", 0, 0, G, 0)
    lay.at("palm_bed", 0, 14, G, 90)
    lay.at("tree", 9, 14, G, 0, dx=-0.5, dy=0.5)
    lay.at("cypress", 9, 0, G, 0, dx=1.0, dy=1.0)
    lay.at("cypress", 9, 7, G, 0, dy=-1.5)

    # ---------------------------------------------------------------- where a body stands: the south side
    for c in (5, 6, 7, 8, 9):
        for r, back in ((7, 0.0), (8, 1.0)):
            x, y = lay.centre(r, c)
            mark("spawn", x + (1.5 if back else -1.5), y, 0.0, turn=0)
    return lay.items, marks


def main():
    items, marks = placements()
    out = os.path.join(HERE, "..", "out", "buildings", "lobby.json")
    with open(out, "w") as fh:
        json.dump({"name": "lobby", "title": TITLE, "size": [COLUMNS * CELL, ROWS * CELL], "placements": items,
                   "marks": marks}, fh, indent=1)
    tris = 0
    for item in items:
        with open(os.path.join(HERE, "..", "out", item["piece"], "report.json")) as fh:
            tris += json.load(fh)["triangles"]
    print(f"lobby: {len(items)} pieces, {tris} triangles, {len(marks)} marks")


if __name__ == "__main__":
    main()
