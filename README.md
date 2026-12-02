# FS25_TabOrder

**Tab Order** - choose the order the Tab key cycles through your vehicles, and which vehicles Tab skips.

- An in-game list of your farm's vehicles, shown in Tab order.
- Drag vehicles up and down with the mouse to set the order.
- Skip vehicles you don't want to land on when tabbing, and bring them back any time.
- Right-click a vehicle in the list to jump straight into it.
- Move the list anywhere on screen. Its position is remembered.
- The camera stays still while the list is open.
- Your order is saved for each savegame and stays the same after customizing a vehicle in the shop.
- Available in 11 languages: en, de, fr, es, it, pl, cz, ru, br, nl, tr.

## Keys

The keys can be changed in the game's controls menu. Look for the entries starting with "Tab Order".

- Open / close the list: left Alt + O
- Move the selected vehicle up / down: left Alt + Up / Down
- Skip / unskip the selected vehicle: left Alt + S

With the list open:

- Left-click a vehicle to select it. Drag it to a new place to change the order.
- Middle-click a vehicle to skip or unskip it.
- Right-click a vehicle to enter it.
- Scroll the mouse wheel to scroll the list when you have more than 18 vehicles.
- Drag the title bar to move the list. Right-click the title bar to put it back in the default spot.

## How it works

- **Tab order.** The game keeps one list of vehicles you can enter, and Tab steps through it from top to bottom. The mod sorts that list to match your order every half second and again right before each Tab press, so Tab and Shift+Tab follow your order using the game's own switching.
- **Skipped vehicles.** A skipped vehicle tells the game it can't be tabbed to, which the game already checks when you press Tab, and it is also moved to the end of the list. It stays in the mod's list, greyed out and tagged, and keeps its place for when you unskip it.
- **Which vehicles are listed.** Every vehicle your farm owns that you can sit in and that the game would normally let you tab to.
- **New vehicles.** Anything you buy is added to the end of the list.
- **Customizing in the shop.** Changing a vehicle's configuration can make the game replace it with a new copy. When a vehicle in your list disappears and the same model for your farm appears within 45 seconds, the new one takes the old one's place and skip setting. The game log shows "Kept tab slot for customized vehicle" when this happens.
- **On foot.** Tab from on foot still takes you to the last vehicle you were in, as in the base game.
- **Camera.** While the list is open, moving the mouse doesn't turn the camera and the scroll wheel doesn't zoom. A gamepad can still move the camera.
- **Saving.** Changes are saved straight away, so you don't need to save the game first. Each savegame has its own file in `modSettings/FS25_TabOrder/`, named `savegame1.xml` and so on. On someone else's server it is named after the server. The list's position on screen is in `settings.xml` in the same folder and is shared by all savegames.
- **Multiplayer.** The order only affects your own Tab key, so each player can have a different order on the same server.

Search `log.txt` for `[TabOrder]` if something doesn't work.

## Download and install

1. Open the [latest release](https://github.com/jhome16/FS25_TabOrder/releases/latest) and download `FS25_TabOrder.zip`.
   Direct link: https://github.com/jhome16/FS25_TabOrder/releases/latest/download/FS25_TabOrder.zip
2. Put the zip file, without unzipping it, in your mods folder:
   - Windows: `Documents\My Games\FarmingSimulator2025\mods`
   - Mac: `~/Library/Application Support/FarmingSimulator2025/mods`
3. Start the game and enable the mod in your savegame.

Do not use "Code > Download ZIP" on this page. That zip has an extra folder level and the game will not load it.
