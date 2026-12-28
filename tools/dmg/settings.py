# Finder layout in points. dmgbuild picks up the Retina background automatically.
app = defines["app"]
files = [app]
symlinks = {"Applications": "/Applications"}
icon = app + "/Contents/Resources/AppIcon.icns"

background = "tools/dmg/background.png"
window_rect = ((180, 160), (640, 400))
icon_locations = {"Kaplya.app": (158, 182), "Applications": (482, 182)}
icon_size = 108
text_size = 13
format = "UDZO"
