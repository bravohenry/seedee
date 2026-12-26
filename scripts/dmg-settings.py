# dmgbuild 的窗口设置，由 scripts/build-dmg.sh 调用。
import os

app = defines["app"]  # noqa: F821
format = "ULMO"
files = [app]
symlinks = {"Applications": "/Applications"}
background = defines["background"]  # noqa: F821
window_rect = ((240, 200), (640, 428))  # 内容 640 × 400，加标题栏 28
default_view = "icon-view"
show_toolbar = show_status_bar = show_tab_view = show_pathbar = show_sidebar = False
icon_size, text_size = 128, 13
icon_locations = {os.path.basename(app): (148, 170), "Applications": (492, 170)}
