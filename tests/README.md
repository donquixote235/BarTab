# BarTab tests

Runs the addon outside the game, against stand-ins for the game's functions
(`wow_stub.lua`), and compares what each test prints with `expected/`.

    python tests/run.py              # every test
    python tests/run.py t_quest      # just one
    python tests/run.py --update     # save the current output as expected

Needs Python 3 and `pip install lupa`. A test with no expected file yet saves
its output; read it over before committing it.

`W.Leatherworking(NS)` sets up the Heavy/Thick Leather and Turtle Scale
recipes; `W.Bags(NS, { [itemID] = count })` fills the bags.

This folder is left out of releases (`.pkgmeta`, and `':!tests'` in the zip build).
