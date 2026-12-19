-- User preferences migrated from userprefs.conf and monitors.conf
-- Loaded via require("userprefs") in ~/.config/hypr/hyprland.lua

-- Monitor scale
hl.monitor({ output = "", mode = "preferred", position = "auto", scale = 1.25 })

-- Input settings
hl.config({
	input = {
		force_no_accel = 0,
		accel_profile = "flat",
		numlock_by_default = true,
		touchpad = {
			natural_scroll = true,
		},
	},
})

-- Window rules
-- Calculator
hl.window_rule({
	name = "user_calc",
	match = { class = "^(org.gnome.Calculator)$" },
	float = true,
	size = "300 400",
})

-- Image viewers
hl.window_rule({
	name = "user_satty_size",
	match = { class = "^(com.gabm.satty)$" },
	size = "700 700",
})
hl.window_rule({
	name = "user_eog",
	match = { class = "^(org.gnome.eog)$" },
	float = true,
	size = "700 700",
})

-- File open dialogs
hl.window_rule({
	name = "user_portal_gtk_size",
	match = { class = "^(xdg-desktop-portal-gtk)$" },
	size = "950 750",
})

-- Sticky notes
hl.window_rule({
	name = "user_sticky",
	match = { class = "^(com.vixalien.sticky)$" },
	float = true,
	pin = true,
})

-- Google login popup in Firefox
hl.window_rule({
	name = "user_firefox_google_login",
	match = { class = "^(firefox)$", title = "^(Sign in - Google Accounts.*)" },
	float = true,
})

-- Key bindings
hl.bind("XF86Calculator", hl.dsp.exec_cmd("org.gnome.Calculator"), {
	description = "[Apps] Calculator",
})

hl.bind("SUPER + F", hl.dsp.exec_cmd("firefox"), {
	description = "[Apps] Firefox",
})

hl.bind("SUPER + Space", hl.dsp.exec_cmd(hyde.sh.window.pin()), {
	description = "[Window Management] Toggle pin",
})

hl.bind("SUPER + L", hl.dsp.exec_cmd("hyde-shell lockscreen"), {
	description = "[Window Management] lock session",
})

-- Environment variables
hl.env("XDG_MENU_PREFIX", "arch-")
