# Battery Studio

[![Version](https://img.shields.io/badge/dynamic/json?url=https%3A%2F%2Fraw.githubusercontent.com%2FConava%2Fdux-plugins%2Fmaster%2FBatteryStudio%2Fplugin.json&query=%24.version&label=version)](https://github.com/Conava/dux-plugins/commits/master/BatteryStudio)
[![Dux Shell](https://img.shields.io/badge/Dux%20Shell-2.2%2B-blue)](https://github.com/duxlabs-dev/dux-shell)
[![License](https://img.shields.io/badge/license-MIT-green)](../LICENSE)

A battery bar widget and popout for the system battery and connected devices, with many styles and options.
It brings back the full set of options of the redesigned battery widget of [Dux Shell](https://github.com/duxlabs-dev/dux-shell) as a plugin.

![The battery widget in the bar next to its popout](screenshots/overview.png)

[Features](#features) | [Installation](#installation) | [Reporting issues](#reporting-issues)

## Features

Bar widget:

- Four battery styles: icon, solid, circle and duo. Icon, solid and circle can be horizontal or vertical. Duo shows the network status inside the battery arc.
- The system battery and any connected device (such as a mouse, keyboard or headset) as entries, separated by a gap, a line or a dot.
- Reorder the entries and set options for each one: show the icon, show the percentage, show only when low. The system battery can also show the remaining time and the charge or discharge rate.
- Percentage and remaining time can be limited to when the battery is discharging.
- Colors: the accent color, the widget colors of the theme, red when low and green while charging, or a color that follows the charge level.
- Scroll over the widget to change the screen brightness.
- Right click cycles the power profile.

Popout:

- Overview of the battery as a line, a ring or a card, with a compact option.
- Statistics for health, temperature, capacity and power, as a grid, compact, chips or a list. Temperature is only offered when the battery reports one.
- Power profile as a circle, segments, buttons or a slider.
- Connected devices as a grid, compact, chips, a list or bars filled to the charge level.
- Every section of the popout can be turned off.

## Installation

Battery Studio requires Dux Shell 2.2 or newer.
It has no other dependencies, except [power-profiles-daemon](https://gitlab.freedesktop.org/upower/power-profiles-daemon) for the power profile: without it the popout shows no profile controls and right click shows an error message.

Install the plugin from Settings > Plugins, or by hand as described in the [README of this repository](../README.md#installation) (folder `BatteryStudio`, id `batteryStudio`).
Enable the plugin and add it to a bar.

All settings are on the settings page of the plugin.
The low battery threshold and the charge limit are part of the Battery settings of the shell, which the page links to.

## Reporting issues

Issues belong in the [issues of this repository](https://github.com/Conava/dux-plugins/issues/new/choose).
The [README of this repository](../README.md#reporting-issues) describes the general steps.

## License

MIT, see [LICENSE](../LICENSE).
