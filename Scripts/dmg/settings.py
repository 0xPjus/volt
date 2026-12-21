# How the disk image looks. Used by Scripts/make-dmg.sh through dmgbuild.
app = "build/Volt.app"
files = [app]
symlinks = {"Applications": "/Applications"}
icon = app + "/Contents/Resources/AppIcon.icns"
background = "Scripts/dmg/background.png"
window_rect = ((240, 180), (660, 472))  # the picture plus the title bar
icon_locations = {"Volt.app": (165, 186), "Applications": (495, 186)}
icon_size = 116
text_size = 13
show_status_bar = show_tab_view = show_toolbar = show_pathbar = show_sidebar = False
format = "UDZO"
