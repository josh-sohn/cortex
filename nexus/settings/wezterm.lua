-- The Protoss colors: a deep space background, psionic blue and a gold accent.
config.colors = {
	background = "#0b0f1a",
	foreground = "#d3dcea",
	cursor_bg = "#ffd75f",
	cursor_fg = "#0b0f1a",
	cursor_border = "#ffd75f",
	selection_bg = "#27406b",
	selection_fg = "#f2f7ff",
	scrollbar_thumb = "#2a3a58",
	split = "#2a3a58",
	ansi = { "#1b2740", "#ff6b6b", "#7fd6a8", "#ffd75f", "#6db3ff", "#b79cf2", "#7fdcff", "#d3dcea" },
	brights = { "#7488aa", "#ff9494", "#a8e8c6", "#ffe9a8", "#a3d1ff", "#d3c2ff", "#b8efff", "#f2f7ff" },
	tab_bar = {
		background = "#101726",
		active_tab = { bg_color = "#1b2740", fg_color = "#ffd75f", intensity = "Bold" },
		inactive_tab = { bg_color = "#101726", fg_color = "#7488aa" },
		inactive_tab_hover = { bg_color = "#1b2740", fg_color = "#d3dcea" },
		new_tab = { bg_color = "#101726", fg_color = "#7488aa" },
		new_tab_hover = { bg_color = "#1b2740", fg_color = "#ffd75f" },
	},
}
config.font = require("wezterm").font("Hack Nerd Font")
config.font_size = 16.0
-- Nothing of the desktop shows through.
config.window_background_opacity = 1.0
-- No title bar, and no tab bar over the one herdr draws.
config.window_decorations = "RESIZE"
config.hide_tab_bar_if_only_one_tab = true
-- The left option key is alt, which alt+a needs; the right one still types special characters.
config.send_composed_key_when_left_alt_is_pressed = false
