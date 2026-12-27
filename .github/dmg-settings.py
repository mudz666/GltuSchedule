"""Finder layout for drag-to-install distribution."""
format = "UDZO"
files = [defines["app"]]
symlinks = {"Applications": "/Applications"}
icon_locations = {"GltuSchedule.app": (145, 130), "Applications": (445, 130)}
window_rect = ((150, 150), (590, 320))
icon_size = 112
text_size = 14
show_status_bar = False
show_toolbar = False
show_pathbar = False
default_view = "icon-view"
