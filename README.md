# MARINA: Boats & Docks

**Version 1.0** · for GTA VI 1.0.2.1 · needs [VISE](#what-you-need) 0.6.2 or newer

Buy boats, jet skis and yachts from an app on your in-game phone, keep them at docks you own, and make them yours with paint, wraps, names and engine upgrades. Everything is saved in your story save.

## What you get

- **The MARINA app on your phone.** 27 boats with pictures and prices, your garage, your docks. Buying happens in the app.
- **Five docks.** Jason's Dock is yours from the start. The other four are for sale.
- **Boats that are really docked.** A boat you buy lies at your dock, tied up the way the game docks its own boats. Take the wheel and cast off.
- **Paint & upgrades.** Colours, seat colours, wraps, graphics, a boat name and a hull number, plus three engine stages and a reinforced hull. Each choice is put on your real boat first, and you only pay to keep it.
- **Bring it to me.** Left your boat somewhere? Have it brought to the nearest water for a fee.
- **Boats stay yours.** Leave one near your dock and it is tied up there once you go. Leave it far away and it stays where you left it, with an icon on the map.
- **Your dock is your dock.** The game's own boats are kept out of your berths, and people there leave you alone.

| The shop | A boat of yours |
|---|---|
| ![The shop](images/marina-shop.png) | ![A boat of yours](images/marina-boat.png) |

## Docks

A dock holds one boat, or two jet skis or kayaks.

| Dock | Where | Price |
|---|---|---:|
| Jason's Dock | Leonida Keys | yours |
| Village Dock | West fishing village | $4,000 |
| Gellhorn Dock | Port Gellhorn | $5,000 |
| Vice City Dock | Vice City | $8,000 |
| Vice Beach Marina | Vice Beach (takes yachts) | $12,000 |

Docks are different sizes. A boat that is too long for a dock is not put there: move it to another dock in the app, or get your money back.

## Boats

| Boat | Kind | Price |
|---|---|---:|
| Crest Kayak | Kayak | $400 |
| Seashark Hydroblast | Jet ski | $8,500 |
| Seashark Azure | Jet ski | $11,000 |
| Seashark Sedna | Jet ski | $13,500 |
| Lure Predator L20S | Skiff | $18,000 |
| Dingus Como | Inflatable | $21,000 |
| Airgator Airboat 09 | Airboat | $25,000 |
| Dingus Nepa | Inflatable | $32,000 |
| Bombora S23 CCS | Fishing | $38,000 |
| Nagasaki Tao | Wake boat | $46,000 |
| Lure Predator L35P | Fishing | $56,000 |
| Hulls Seacab | Water taxi | $64,000 |
| Shitzu Squalo | Cruiser | $70,000 |
| Rugger Hemming | Work boat | $85,000 |
| Hulls Sea Enchantress | Dive boat | $95,000 |
| Rugger Rhode | Sport fisher | $105,000 |
| Clarion | Speedboat | $115,000 |
| Speeder 700 GT | Speedboat | $125,000 |
| Calder Shasa | Cruiser | $150,000 |
| Blade 500 | Race boat | $175,000 |
| Rugger Fortune | Tug | $185,000 |
| Rugger Cretacean | Trawler | $220,000 |
| Calder Torlan | Yacht | $300,000 |
| Calder Marquis | Sailing yacht | $340,000 |
| Calder Dibnah | Yacht | $650,000 |
| Calder Yakuruna | Yacht | $850,000 |
| Calder CB69 | Yacht | $1,300,000 |

Selling a boat back pays 60% of its price.

## Paint & upgrades

Open your boat in the app's garage while you stand near it.

![Make it yours](images/marina-make-it-yours.png)

- **Colours:** the boat's colour, a second and third colour where the boat has them, and the seats.
- **Wraps and graphics:** the game's own prints for that model.
- **Name and hull number:** painted on the boat, on the models that carry them.
- **Motor and canopy:** on the few boats the game has other parts for.
- **Engine:** three stages, each a real step up in power and top speed.
- **Reinforced hull.**

Paint costs from $50 to a few thousand dollars, by the price of the boat. A factory wrap comes off when you choose a colour that it would hide, and the app says so before you pay. A wrap you paid for is never taken off for you.

## What you need

- GTA VI for PC, version 1.0.2.1, in a build that loads VISE mods.
- **VISE 0.6.2 or newer** (the script loader these mods run on), with its `scripts\lib` folder in place.

## Install

1. Close the game.
2. Copy the `bin` folder from this download into your game build's folder, next to the `bin` that is already there. Say yes to merging the folders.
3. Start the game. MARINA is on the phone's home screen.

It works beside [SKYPORT: Planes & Hangars](../skyport-planes-and-hangars).

## Remove

Close the game and delete `bin\scripts\boats_and_planes.luau`, `bin\scripts\boats_and_planes` and `bin\scripts\lib\marina`. Your story save keeps working.

## Settings

`bin\scripts\lib\marina\config.luau`:

- `PAINT = false` switches paint and upgrades off.
- `MAP_ICONS`: `"mod"` (the mod's icons), `"game"` (the game's own) or `"off"`.
- `TEST = true` makes everything about $10 with quick delivery, for trying the mod out.

## Good to know

- **Save your game** to keep what you bought.
- The game does not let a mod delete a boat. A sold or replaced boat is hidden and sinks out of the world. At most 24 are left over in one session; after that, new boats wait until the game is restarted.
- A new boat may take a few seconds to appear at its dock while its paint goes on, and there can be small hitches during that time.
- Motors and canopies are only offered where the game knows the parts. On the Lure Predator L20S, Bombora and Lure Predator L35P they may not be offered.
- If something goes wrong, the mod writes what it did to `bin\vise.log`.

## Credits

Boat names are the game's own (Rockstar Games / Take-Two Interactive). This repository holds no game files or game pictures. This is a fan mod, not connected to or approved by them.
