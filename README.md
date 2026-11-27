# Pinscreen

<img src="Icon/AppIcon-preview.png" width="96" align="right" alt="">

A pin-art board for iPhone and iPad, which also runs on Mac as the iPad app. You paint, and the paint becomes a grid of coloured cubes that spring up out of the board.

- **Rendering:** plain rasterised Metal. Every cube is drawn in one instanced call (as a box, or a rounded cube with a softened top edge when Roundness is up; boards over ~245 × 245 cubes always draw boxes), with simple directional plus ambient light, a soft highlight, darker cube feet, and 4× MSAA. The view only draws while something moves (springs, the camera, a stroke) and is idle otherwise.
- **Tools:** brush, eraser, stamp and gradient (B, E, S, G; Tab switches brush and eraser). Each keeps its own size, tip and lift, set from the panel on the left, and remembered between launches. On iPhone only the selected tool shows its name.
- **Stamps:** press to drop a shape (dome, pyramid, cone, crater, ring or star), drag to move it, let go to set it. One undo step. It uses the tip size, lift, colour, meld and height only, and follows symmetry.
- **Gradients:** editable objects on the board, not paint. With the gradient tool, drag out a new one (from the current colour to none, lifting by the panel's lift). Drag either end to change it, or a linear one's middle dot to move it whole. The panel then edits the selected one: lift at each end, colour at each end (tap a dot for the current colour or none), linear or radial, swap ends, delete (or the Delete key). Gradient lifts add to the paint's; their colours show where nothing's painted. They're stored in the board's settings, so thumbnails and exports include them, and every change can be undone.
- **Height only:** the mountain button (brush and stamp) changes heights and never colours.
- **Ripples:** press and hold the board with a finger (brush or eraser) to send a wave through the cubes, or press R. It only moves what's drawn; the art doesn't change.
- **Photos:** More › Import photo replaces the board with a photo (colours only, or colours and heights by brightness; you can undo it). The New Pinscreen sheet's Photo card makes a new board shaped like the photo. No photo-library permission is needed (the system picker).
- **Honeycomb:** a board setting that packs pointy-topped hexagonal columns on offset rows instead of cubes (roundness doesn't apply).
- **Tips:** TipKit tips, one at a time: gestures, lift, stamps and gradients, symmetry, and (after a few strokes) ripples.
- **Lift:** the second slider lifts (up) or lowers (down) the cubes a brush touches *by* that amount, relative to where they are. The middle leaves heights alone, so the brush just recolours and the eraser just removes colour (cubes keep their height, in the unpainted colour). Double-tap the slider to snap back to the middle. Solid tips move whole levels ("+2", "−1"); the soft tip moves a percentage. Each stroke applies its lift once.
- **Meld:** the drop button in the brush panel mixes the brush colour into what's already there (in linear light) instead of painting over it.
- **Tips:** *round* and *square* are solid: they move cubes by whole levels, so flat colour always lands exactly on a level and never dithers. Square tips line up with the grid for pixel art. *Soft* is big and feathered: its lift fades towards the edge, so you can sculpt hills, slopes and pits. Where a height falls between two levels, a fine ordered dither picks the level above or below.
- **Colour:** the current palette's swatches sit in a rail on the right, with a rainbow strip for any other hue. The palette button at the top of the rail opens a list of every palette, visible at once. *Mine* is your own (shared by all boards): + adds the current colour, long-press a swatch to remove it, or long-press any preset swatch to add it to Mine. Each cube is one solid colour.
- **New pinscreen:** the + on the shelf opens a sheet with blank boards (square, portrait, landscape) and a Photo card, and a gallery of nineteen finished pieces to start from: Sunset, Dunes, Ripple, Islands, Ziggurat, Bloom, Aurora, Weave, Equaliser, Moon, Hive and Mosaic (honeycomb), Dusk (made only of editable gradients), Tiles, Terraces, Checkers, Swell, Rainbow and Spiral. It opens page-sized on iPad and Mac. Picking one makes an ordinary, editable board with that piece's settings (`Pinscreen/Core/Gallery.swift`, all painted in code).
- **Symmetry:** the bottom bar's symmetry menu (or M on a keyboard) repeats every stroke across the board's middle: *Mirror* (left/right), *Four Ways* (and top/bottom), and on square boards *Kaleidoscope* (eight ways, across the diagonals too). Dashed lines show the axes. Remembered between launches.
- **Zoom:** pinch to zoom in up to 3× (a little gentler than the fingers) (pinch-and-drag pans while zoomed; plain two-finger drags still orbit). On a Mac trackpad pinch zooms about the pointer; ⌘+, ⌘− and ⌘0 work from a keyboard. A badge in the top bar shows the zoom and taps back to the whole board.
- **Apple Pencil:** pressure sets the tip size, hovering shows the tip's outline on the board (a pointer does too), and double-tap or squeeze follow the system setting (switch to the eraser, or hide and show the side panels). With "Only Draw with Apple Pencil" on, one finger orbits instead.
- **Cubes:** count (12–500 across), size, roundness, height (up to 20× a cube's width), height levels (2–20), and the colours of unpainted cubes (default 5% linear grey) and the base plate. The backdrop is an 11% linear grey, tinted by the board's colours. Controls follow the system light/dark appearance. The biggest brush grows with the board, so big boards can still be covered quickly.
- **Light:** one fixed lamp, 50° above the horizon over the board's top-left corner. It turns with the board.
- **Backdrop:** a slowly drifting [ColorfulX](https://github.com/Lakr233/ColorfulX) gradient, shared by the shelf and the editor. It's always mostly black, tinted by the board's own colours. It's the only thing that animates all the time (30 fps, half resolution).
- **Feedback:** haptics, synthesised clicks, and springy cubes.
- **Shelf:** a carousel of your pinscreens (square, 2:3 or 3:2). Opening one grows the board straight out of its card, and closing shrinks it back in. Rename, duplicate or delete from the context menu. Everything is stored in UserDefaults.
- **Export:** a 2048 px PNG (2304 px on the long side for 2:3 boards), always straight down with the whole frame and some room around it, on a solid backdrop. A slow export shows an "Exporting…" card; a quick one shows nothing.

Two fingers orbit the board. On a Mac trackpad, scroll up and down to tilt and twist to turn. Tap with two fingers to undo, three to redo.

Board settings are a glass panel that's part of the editor, not a sheet. On wide screens it sits on the right and the board glides into the space left of it; on narrow screens it takes the bottom half with the board above. You can keep drawing either way.

All text uses Pinscreen Blocks (`Pinscreen/App/PinscreenBlocks.ttf`), a block font made from Stipple's 5x7 pixel digits extended to the rest of ASCII. It's generated by `python3 Checks/make-block-font.py` and registered at launch in `BlockFont.swift`, so it needs no Info.plist entry.

## Open

Open `Pinscreen.xcodeproj` in Xcode 27 and run the `Pinscreen` scheme. The only package is ColorfulX. Targets iOS/iPadOS 27.

## Layout

| Folder | What |
|---|---|
| `Pinscreen/Core` | Settings, paint canvas (a colour and a height per texel; boards saved in the older two-colour format convert on load), paint-to-height and springs (`PinField`), camera, light, backdrop palette and GPU uniforms. No UIKit. |
| `Pinscreen/Render` | `Shaders.metal` (one vertex and one fragment function for the cubes) and `PinRenderer.swift` (the pipeline, shared by the live view and still renders). |
| `Pinscreen/UI` | Shelf, editor, settings panel, the Metal view and the editor model. |
| `Pinscreen/Library` | `PinscreenStore`, the UserDefaults store and thumbnail queue. |
| `Pinscreen/Feedback` | Haptics and click synthesis. |
| `Checks` | Checks that don't touch the app. |
| `Icon` | A rendered preview of the icon. The icon itself is `Pinscreen/AppIcon.icon`, made for Icon Composer. |

## Checks

```sh
Checks/run-render-check.sh /tmp/pinscreen-out   # renders demo boards on the Mac, checks the camera matrix against touch mapping and the editor's placement against the shelf thumbnail, times frames
Checks/run-stroke-check.sh                      # brushes vs plain per-texel maths, partial vs full pin solves, undo/redo, old-format boards (Checks/Fixtures), stroke timing; pass -Onone to time a Debug-like build
Checks/typecheck.sh                             # typechecks the app against the iOS SDK (ColorfulX stubbed)
```
