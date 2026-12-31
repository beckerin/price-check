<p align="center">
  <img src="docs/hotkey.png" width="736" alt="A costume's tooltip in the game and, next to it, the Price Check window with its median price and latest sales in coins">
</p>

# Price Check

The price history of any item on the Wartale Market, without leaving the game: point at an item, press **Ctrl + D** and see what it has sold for, in **gold** or **coins**. The addon recognizes the aging, mix and sockets of your copy of the item.

Current version: **0.1.0**

---

## Contents

- [Installation](#installation)
- [Getting started](#getting-started)
- [The window](#the-window)
- [Ctrl + D](#ctrl--d)
- [Searching by name](#searching-by-name)
- [Aging, mix and sockets](#aging-mix-and-sockets)
- [Where the prices come from](#where-the-prices-come-from)
- [Commands](#commands)
- [Troubleshooting](#troubleshooting)
- [Disabling or uninstalling](#disabling-or-uninstalling)
- [License and credits](#license-and-credits)

---

## Installation

The addon's folder **must be named `price-check`**. The game won't load it under any other name.

**Downloading the ZIP**

1. On the [repository](https://github.com/beckerin/price-check) page, click **Code**, then **Download ZIP**.
2. Extract the file.
3. Rename the extracted folder to `price-check` (GitHub adds the branch's name to it, as in `price-check-main`).
4. Put the folder in `addons`, inside the game's folder.

**Using git**

Inside the game's `addons` folder:

```
git clone https://github.com/beckerin/price-check.git
```

It should look like this:

```
Wartale\
  addons\
    price-check\
      price-check.toc
      price-check.lua
      price-check.uiml
      price-check.uiss
      ...
```

**Turn addons on in the game:** the **Enable AddOns** option, in the settings (General → Personalization), is off by default. Then log in with a character. If the game was already open, type `/reload` in the chat.

**Updating:** replace the folder with the new version (or run `git pull` inside it) and type `/reload`. Your settings are kept.

---

## Getting started

1. Point at an item in your bag, or one you are wearing, and press **Ctrl + D**.
2. The window opens with the median price and the latest sales.
3. Choose **Gold** or **Coins**, and the period.
4. Drag the window by its title bar to wherever you like.

For an item you don't have, type **`/pc`** followed by its name.

---

## The window

<p align="center">
  <img src="docs/window.png" width="373" alt="The Price Check window: currency, period, aging, mix and sockets, the median price and the latest sales">
</p>

| Part | What it shows |
|---|---|
| Title | the item you looked up, with its aging and mix |
| **Gold** / **Coins** | the currency of the sales; the two are never mixed |
| **7 days** / **30 days** / **All** | the period |
| **Age**, **Mix**, **Socket**, **Ext.** | [what sets one copy apart from another](#aging-mix-and-sockets) |
| **Median** | the median price in the period |
| **Min**, **Max**, **sold** | the lowest price, the highest price and the number of sales |
| List | the 5 latest sales, with date and price |

The currency and the period are saved, and so is the position you drag the window to. **Ctrl + D** opens the window next to the item, without changing the saved position. Press **Esc** or click the **x** to close it.

---

## Ctrl + D

With the mouse over an item in your bag or one you are wearing, the hotkey looks up **that exact copy**: its aging, mix, sockets and gems are already filled in.

<p align="center">
  <img src="docs/mix.png" width="642" alt="An armor with a mix and a Topaz +15 gem: the window has the same mix, socket and gem already chosen">
</p>

- It also works on items in **another player's shop**, as long as the shop doesn't have different copies of the same item: the game doesn't say which one you are pointing at.
- It also works on items **linked in the chat**. If recent messages have different copies of the same item, the addon uses the newest one and tells you in the chat.
- The hotkey does nothing while you are typing in the chat.
- If the addon can't read the copy's details, which may happen with items that aren't yours, the title shows **(details not read)** or **(sockets not read)**, and the price ignores what is missing.

---

## Searching by name

`/pc phantom armor` looks up the plain item, with no aging, mix or sockets. Adjust whatever you need in the window.

Some items have a `+N` in their own name, such as **Triadic Earrings +2**. The addon looks for the full name first. If no shop lists an item with that name, it drops the `+N` and tells you in the chat:

| You type | What it looks up |
|---|---|
| `/pc triadic earrings +2` | Triadic Earrings +2 |
| `/pc phantom armor +15` | Phantom Armor, with no aging |

An item can only be found by name **while a shop lists it**. Once found, it is remembered. If the name isn't exact, similar names are shown in the chat.

---

## Aging, mix and sockets

| Row | How to use it |
|---|---|
| **Age** | the `-5`, `-1`, `+1` and `+5` buttons |
| **Mix** | click to open the list, scroll with the mouse wheel and click a mix |
| **Socket** and **Ext.** | choose the socket's color, then the gem: `-` (empty), `+3`, `+9` or `+15` |

The socket colors:

| Color | Socket |
|---|---|
| Gray, with an `x` | none |
| Red | Ruby |
| Light blue | Aquamarine |
| Green | Emerald |
| Orange | Topaz |
| Purple | Amethyst |
| Multicolored | Prismatic |

Point at a color to see its name.

A **Prismatic** socket takes a gem of any color. When it has one, a **Gem** row appears under it to choose which. Here, two Prismatic sockets, the first with a Ruby +15:

<p align="center">
  <img src="docs/sockets.png" width="366" alt="The Socket, Gem and Ext. rows: Prismatic and +15 are lit, and the red gem is chosen">
</p>

- A mixed item can't be aged: choosing one clears the other.
- Rows that don't apply to the item are hidden. Earrings, for example, show neither Age nor Mix.

---

## Where the prices come from

From Wartale's official API, with the Market sales of the main game.

- Only sales with **the same aging, mix, sockets and gems** count. A rare combination may have none. If so, try **All**, the other currency, or remove the gem.
- The item's stats are **not** told apart: the median mixes good and bad copies.
- Prices far outside the usual range are dropped by the API itself.
- **All** starts on October 1, 2025.
- Dates are in the game server's time.

---

## Commands

`/pricecheck` does the same as `/pc`.

| Command | What it does |
|---|---|
| **Ctrl + D** | looks up the item under the mouse |
| `/pc` | shows the list of commands |
| `/pc <item name>` | looks up an item by name |
| `/pc show` | shows the window |
| `/pc hide` | hides the window |
| `/pc debug` | copies the data of the last item you pointed at, to report a problem |

---

## Troubleshooting

**The addon doesn't show up.** Check that **Enable AddOns** is on in the game's settings, that the folder is named `price-check` and that `price-check.toc` is directly inside it. Type `/addons` to see its state and, if it is disabled, `/addons enable price-check` followed by `/reload`.

**"The web API refused access".** The server only opens the API to accounts that have a character at level 152 or higher. The required level is set by the server and may change; the addon can't get around it.

**"No sales for gold in this period" (or "coins").** Nobody has sold that exact combination in that currency and period. See [Where the prices come from](#where-the-prices-come-from).

**"Not found" or "No exact match".** No shop lists an item with that name right now. Check the name, or try again later.

**"The mixes of this kind of item aren't known".** The addon doesn't know this kind of item yet. Please report the code shown in the message and the item's name.

**The aging, mix or socket is wrong.** Press **Ctrl + D** on the item, type `/pc debug` and paste the copied text into an [issue](https://github.com/beckerin/price-check/issues). The text has the data of that item, of its other copies in your bag, and the list of mixes. If no copy is found, it also has another item from your bag as an example. For an item linked in the chat, it includes up to 3 messages with that item and the names of who sent them: remove those if you'd rather not share them.

---

## Disabling or uninstalling

- To disable: `/addons disable price-check`, then `/reload`.
- To uninstall: delete the `addons\price-check` folder.

Your data is kept in the game's data folder, in `save\addons\<your account>`. Delete this file if you want to remove it too:

- `SavedVariables\price-check.lua`: settings, window position, items already found by name and the last debug data.

---

## License and credits

The code is free, under the [MIT license](LICENSE): you may use, edit, republish and build other addons from it. Just keep the copyright notice and the license text.

The license **does not cover the game's artwork** shown in the screenshots in `docs/`, which belongs to its respective owners. This is a community addon, not an official Wartale product.

- Author: Diego Paiva.
- Special thanks to [ZecaDaFoice](https://wartale.com/profile/40799-zecadafoice/) ([taoalu](https://github.com/taoalu) on GitHub), author of [Boss Timers](https://github.com/taoalu/bosstimers), which parts of this code come from (MIT, by taoalu and contributors).
