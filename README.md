# Makelist

A World of Warcraft addon for the **Forever** client (Interface 16001). It keeps lists of the recipes you plan to craft and tracks the materials for them.

- Put recipes on a list, with how many times you want to craft each.
- A see-through panel shows every material the list needs: how many you have, how many you still need, and where they are (bags, bank, mail, your other characters, guild banks).
- Materials are grouped by what is left to do: buy or collect, fetch, craft, or ready in your bags.
- A material you can craft can be opened to show, and track, the materials it needs in turn.

Makelist reads inventories from the **Syndicator** addon, which must be installed and enabled.

## Install

Copy the `Makelist` folder into `World of Warcraft\_forever_\Interface\AddOns` and restart the game.

## Use

**Adding recipes.** Open a profession, then either:

- Alt-click a recipe in its list (Alt-right-click takes one off), or
- select a recipe and type `/mk add`.

**The panel.** Drag it anywhere. Its controls appear while the mouse is over it:

- the list's name at the top opens the menu for switching, adding, renaming and deleting lists;
- the gear opens the options: what counts as owned (other characters, guild banks, realm, faction), how dark the panel is, locking, and how recipes are added;
- `x` hides the panel, and the bottom-right corner resizes it.

On a recipe row, `-` and `+` change how many to craft and `x` removes it. Crafting a recipe lowers its amount by itself.

**Crafting tree.** A material that one of your recipes makes has a `+` beside it. Click it to craft what you are short of instead of buying it: the materials for those crafts appear underneath and are tracked the same way. Makelist learns what each recipe makes when a profession window opens, so open each profession once on the character that has it.

## Commands

`/makelist` and `/mk` are the same.

| Command | What it does |
| --- | --- |
| `/mk` | Show or hide the panel |
| `/mk show`, `/mk hide` | Show it, or hide it |
| `/mk add` | Add the recipe selected in the profession window |
| `/mk add <recipe link or ID> [amount]` | Add a recipe to the current list |
| `/mk lists` | Show your lists |
| `/mk new <name>` | Start a new list |
| `/mk use <name or number>` | Switch to another list |
| `/mk rename <name>` | Rename the current list |
| `/mk clear` | Remove every recipe from the current list |
| `/mk delete` | Delete the current list |
| `/mk reset` | Put the panel back in the middle of the screen |
| `/mk help` | List the commands |

## Development

`tests` holds checks that run without the game. They need Node.js:

```
cd tests
npm install
npm test
```

The run parses every file in the TOC as Lua 5.1, then loads the addon against a mocked game API (`tests/harness.lua`) and exercises it. The mock only accepts real widget method names, so a misspelled call fails there. It cannot show how the addon looks: that still needs the game.

## Releasing

Pushing a tag that starts with `v` publishes a release. The tag is the version number:

```
git tag -a v0.4.0 -m "v0.4.0"
git push origin v0.4.0
```

The release workflow (`.github/workflows/release.yml`) then runs the checks above, packages the `Makelist` folder with the version written into it, and attaches the zip to a GitHub release. A tag containing `alpha` or `beta` is published as that kind of file.

The same run uploads the file to CurseForge. That upload relies on two things: the project ID in the `## X-Curse-Project-ID` line of `Makelist/Makelist.toc`, and a repository secret named `CF_API_TOKEN` holding a CurseForge API token. `.pkgmeta` sets what goes into the package and lists Syndicator as a required dependency.

A copy of the `Makelist` folder taken straight from this repository reports its version as `dev`.

## License

MIT. See [LICENSE](LICENSE).
