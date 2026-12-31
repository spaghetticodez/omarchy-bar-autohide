# Bar Autohide

Hides the Omarchy bar. Move the pointer to the screen edge and the bar comes back. It hides again about a second after the pointer leaves the bar.

Tested on Omarchy 4.6.3. This plugin needs the Omarchy 4 bar and does not work with Waybar.

Original plugin by [Eric van Riet Paap](https://github.com/ericvrp/omarchy-bar-autohide). This fork keeps that work going.

## What it does

- Hides the bar when it starts.
- Shows the bar when the pointer touches the bar's edge.
- Hides the bar again about a second after the pointer leaves the bar.
- If you show the bar yourself while it is hidden, it stays visible. Hide it again, then touch the screen edge to bring it back.
- Works on the top, bottom, left, or right edge, and on more than one screen.
- Turning the plugin off shows the bar.

## Install

```bash
omarchy plugin add https://github.com/spaghetticodez/omarchy-bar-autohide.git --enable
```

## Update

```bash
omarchy plugin update ericvrp.bar-autohide
```

Omarchy updates the plugin from the repository you installed it from. The plugin ID is the same in both repositories.

## Turn off

```bash
omarchy plugin disable ericvrp.bar-autohide
```

## License

[MIT](LICENSE). No warranty.
