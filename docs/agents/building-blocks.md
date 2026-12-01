# Building blocks

The owner's own libraries come first under "Don't reinvent the wheel" (House rules). Use one before
you write a graph, a container or an operator chain by hand, and before you add a third-party package
that does the same job. To add one, put a row in `PACKAGES` (`scripts/modules.py`) under its identity,
which is the repository's name in lowercase (`swiftprng`). Then list a product among a module's
dependencies as `"<identity>/<Product>"` (`"swiftprng/Generators"`), spelled as the session's list
spells them.

## How they are found

Nobody lists them. `.claude/settings.json` runs `scripts/building_blocks.py --hook` when a Claude
Code session starts, and its output, one line per library with its README's opening, status and
products, joins the session's context. A library is a repository of the owner's, neither a fork
nor archived, whose Package.swift names its package after the repository and offers `.library`
products, that has a release tag, and whose template stamp says `library` or that has no stamp. A
new library is in every session once its repository has a release; an app, a server or a game
never is. The answer is cached for six hours (`~/.cache/building-blocks`). The hook needs `gh`,
signed in; without it, or offline, it gives the last cached list, or nothing. Run
`python3 scripts/building_blocks.py` to see the list fresh.

A library whose line reads badly needs its README fixed: the line takes the first sentence of the
first paragraph of prose, past headings, badges, quotes, lists and code.

## Status

A 1.x library takes minor releases without API breaks, so its `PACKAGES` row is a bare version. A
0.x library may break its API in any minor release, so its row is `minor:<version>` (`check()`
refuses a bare one). Most are 0.x and still growing: read the library's backlog before you
hand-write something it plans. A private repository is out of reach for a public project, because
SwiftPM resolves dependencies without the owner's credentials. Only a private project can depend on
one. Work in progress means the README asks not to depend on it yet.

## Notes

- SwiftPRNG: every seeded test, and any program whose randomness must replay, draws from it. Never
  hand-write a generator. `Xoroshiro128Plus(seed:)` gives the same numbers as a hand-written
  `SeededRandomNumberGenerator` (xoroshiro128+ seeded by SplitMix64), so replacing one changes no
  pinned value.
- DependencyInjection: any seam a test needs to replace (clocks, network, storage). Tests wrap
  their body in `withTestContainer { }` and register doubles there.
