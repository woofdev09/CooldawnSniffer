# CooldawnSniffer

Pick a mount or glider ability, click a spot on screen, and its icon tracks the cooldown there.

## Install

**With the Classic Addon Manager:** search for *CooldawnSniffer* and install.

**By hand:**
1. Copy the `CooldawnSniffer` folder into `Documents/AAClassic/Addon/`
2. Add the line `CooldawnSniffer` to `Addon/addons.txt`
3. Restart the game. The folder name must stay exactly `CooldawnSniffer`, and the `.data` folder inside it must be kept (the game can't create folders).

## Use

1. Open it from the ESC menu ("Addon Options") or the addon manager gear.
2. Pick a mount or glider on the left, then one of its abilities. Press **Place on screen**.
3. Click where you want it. Right-click or Cancel backs out.

The outline is 42x42 screen pixels (one action bar square) at any UI scale. Icons sit slightly
inside it, and clicks pass through them.

**Sharing a square:** click inside a square you already use and the abilities share it, up to 4.
They fill bottom right, bottom left, top right, top left in the order you placed them. To rearrange
them, select one and pick a corner under its buttons; it swaps with the ability already there. The outline
turns green when you are about to share, red when the square is full. The game does not tell addons
where the action bar squares are, so line up the first one yourself; the rest snap to it.

**New abilities:** just use them. Each skill files itself under the mount it was used on about a
second later, marked "needs cooldown" or "needs name + cooldown" until you fill those in and press
Save. **Change icon** cycles through icons for skills that come without one. **Hide ability** moves
one to the "Hidden" group at the bottom of the mount list, where it can be restored.
**Delete** (press twice) takes an ability off that mount's list; it comes back if you use it again, so
hide the ones you never want to see.

The grey text beside a name is the time left, or "used 12s ago" for abilities with no cooldown entered.

The mount you have out, or the glider you are using, is at the top in blue. An ability used on several mounts is listed under
each.

**How it knows:** the game does not tell addons about mount skills, so use is worked out from the
skill's buff appearing (on the mount or on you) or, for skills with no buff, from the mount's mana
dropping by that skill's cost. The countdown then runs for the seconds you entered. When two skills
on a mount cost about the same, the icon starts about a second late, but with the right time left.

**Gliders:** the glider is recognised while you glide. Its skills cost no mana, so only those that put a
buff on you can be tracked. If a song or potion used in the air gets listed, hide it.

Limits: a mount skill with no mana cost is not added by itself; two no-buff skills on one mount costing
within about 8 mana of each other cannot be told apart, unless one of them charges a second time;
and mana skills are tied to the mount's name, so renaming the mount means adding them again. Timers
reset on reload.

**Record** (top right) logs the raw signals to `.data/record.txt` for troubleshooting.

## Your data

Your abilities, cooldowns and icon spots are saved in `CooldawnSniffer/.data/settings.txt`, with a backup
in `settings_backup.txt`. The addon manager keeps the `.data` folder when it updates the addon. If you
update by hand, keep your `.data` folder.

Settings from version 1.6.1, which were in the Addon folder itself, are copied over automatically the
first time. The old `CooldawnSniffer_*.lua` files there can be deleted afterwards.

## Licence

MIT, see [LICENSE.txt](LICENSE.txt).
