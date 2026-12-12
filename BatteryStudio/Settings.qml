pragma ComponentBehavior: Bound

import QtQuick
import qs.Common
import qs.Services
import qs.Modules.Plugins
import qs.Modules.Settings.Widgets
import "Options.js" as Options

PluginSettings {
    id: root

    pluginId: "batteryStudio"

    // loadValue isn't reactive; bindings read rev so they update after a save.
    property int rev: 0
    property var heldService: null

    readonly property var service: pluginService?.pluginDaemonInstances["batteryStudio"] ?? null
    readonly property bool batteryAvailable: !!service?.batteryAvailable
    readonly property bool hasDevices: !!service?.hasDevices
    // Without a battery the popout leads with the lowest device instead.
    readonly property bool hasHero: value("batteryPopoutBattery") && (batteryAvailable || (value("batteryPopoutDevices") && hasDevices))

    readonly property var colorLabels: [I18n.trFor("batteryStudio", "Primary", "battery settings: color option, accent color, red when low, green while charging"), I18n.trFor("batteryStudio", "Theme", "battery settings: plain widget colors, like other bar widgets"), I18n.trFor("batteryStudio", "Low and charging", "battery settings: red when low, green while charging"), I18n.trFor("batteryStudio", "Level", "battery settings: charge level indicator colors")]
    readonly property var layoutLabels: [I18n.trFor("batteryStudio", "Grid", "battery settings: popout section layout option"), I18n.trFor("batteryStudio", "Compact", "battery settings: popout section layout option, tighter than grid"), I18n.trFor("batteryStudio", "Chips", "battery popout layout: small chips with icon and value"), I18n.trFor("batteryStudio", "List", "battery settings: popout section layout option")]
    readonly property var deviceLayoutLabels: layoutLabels.concat([I18n.trFor("batteryStudio", "Bars", "battery popout devices layout: rows filled to the battery level")])
    readonly property var detailLabelByKey: ({
            "health": I18n.trFor("batteryStudio", "Health", "noun, battery health percentage label"),
            "temperature": I18n.trFor("batteryStudio", "Temperature", "battery temperature"),
            "capacity": I18n.trFor("batteryStudio", "Capacity", "battery energy capacity stat label"),
            "power": I18n.trFor("batteryStudio", "Power", "battery stat label, charge or discharge rate in watts")
        })
    // A battery that reports no temperature has nothing to show for it.
    readonly property var detailKeys: Options.DETAILS.filter(key => key !== "temperature" || (service?.temperature ?? 0) > 0)
    readonly property var detailLabels: detailKeys.map(key => detailLabelByKey[key])
    readonly property var styleLabelByKey: ({
            "line": I18n.trFor("batteryStudio", "Line", "battery settings: popout gauge style option"),
            "ring": I18n.trFor("batteryStudio", "Ring", "noun, battery widget ring gauge style option"),
            "card": I18n.trFor("batteryStudio", "Card", "battery settings: popout gauge style option, filled card")
        })

    function value(key) {
        rev;
        return Options.value({
            [key]: loadValue(key, undefined)
        }, key);
    }

    function save(key, v) {
        saveValue(key, v);
        rev++;
    }

    function shownDetailLabels() {
        const shown = value("batteryPopoutDetails");
        return detailLabels.filter((label, i) => shown.indexOf(detailKeys[i]) >= 0);
    }

    // Keeps a hidden Temperature choice saved while the battery reports none.
    function setDetail(index, selected) {
        const shown = value("batteryPopoutDetails");
        save("batteryPopoutDetails", Options.DETAILS.filter(key => key === detailKeys[index] ? selected : shown.indexOf(key) >= 0));
    }

    // The temperature is only read while someone holds a ref, so the page holds one while it's on screen.
    function syncTemperatureRef() {
        const wanted = visible ? service : null;
        if (wanted === heldService)
            return;
        heldService?.removeTemperatureRef();
        heldService = wanted;
        heldService?.addTemperatureRef();
    }

    onVisibleChanged: syncTemperatureRef()
    onServiceChanged: syncTemperatureRef()
    Component.onCompleted: syncTemperatureRef()
    Component.onDestruction: heldService?.removeTemperatureRef()

    Connections {
        target: root.pluginService
        function onPluginDataChanged(changedId) {
            if (changedId === root.pluginId)
                root.rev++;
        }
    }

    component BarToggle: SettingsToggleRow {
        required property string key

        width: parent.width
        paintBackground: false
        checked: root.value(key)
        onToggled: checked => root.save(key, checked)
    }

    component ChoiceRow: SettingsButtonGroupRow {
        required property string key

        values: Options.CHOICES[key]
        value: root.value(key)
        fallbackValue: Options.DEFAULTS[key]
        onValueSelected: selected => root.save(key, selected)
    }

    Column {
        width: parent.width
        spacing: Theme.spacingL

        SettingsCard {
            ChoiceRow {
                key: "batteryColorMode"
                text: I18n.trFor("batteryStudio", "Color", "battery bar widget: how the battery is colored")
                visible: root.batteryAvailable || root.hasDevices
                model: root.colorLabels
            }

            SettingsToggleRow {
                text: I18n.trFor("batteryStudio", "Scroll wheel")
                visible: BrightnessService.brightnessAvailable
                checked: root.value("scrollEnabled")
                onToggled: checked => root.save("scrollEnabled", checked)
            }

            ChoiceRow {
                key: "batterySeparator"
                text: I18n.trFor("batteryStudio", "Separator", "battery bar widget: what sits between its entries")
                model: [I18n.trFor("batteryStudio", "Gap", "battery bar widget separator: plain space"), I18n.trFor("batteryStudio", "Line", "battery bar widget separator: thin line"), I18n.trFor("batteryStudio", "Dot", "battery bar widget separator: small dot")]
            }

            SettingsNavRow {
                iconName: "battery_alert"
                title: I18n.trFor("batteryStudio", "Low threshold")
                onClicked: PopoutService.openSettingsWithTab("battery")
            }
        }

        SettingsCard {
            title: I18n.trFor("batteryStudio", "Entries", "battery bar widget: ordered list of batteries and devices shown in the bar")

            StudioDeviceEditor {
                saved: root.value("batteryDevices")
                devices: root.service?.devices ?? []
                systemAvailable: root.batteryAvailable
                systemIcon: root.service?.iconName ?? "battery_full"
                onEntriesEdited: entries => root.save("batteryDevices", entries)

                systemDetails: Component {
                    Column {
                        width: parent.width
                        spacing: Theme.spacingXS

                        BarToggle {
                            key: "showBatteryPercent"
                            text: I18n.trFor("batteryStudio", "Show percentage")
                        }

                        BarToggle {
                            key: "showBatteryPercentOnlyOnBattery"
                            enabled: root.value("showBatteryPercent")
                            text: I18n.trFor("batteryStudio", "Only on battery")
                        }

                        BarToggle {
                            key: "showBatteryTime"
                            text: I18n.trFor("batteryStudio", "Show remaining time")
                        }

                        BarToggle {
                            key: "showBatteryTimeOnlyOnBattery"
                            enabled: root.value("showBatteryTime")
                            text: I18n.trFor("batteryStudio", "Only on battery")
                        }

                        BarToggle {
                            key: "showBatteryPowerCharging"
                            text: I18n.trFor("batteryStudio", "Show charge rate", "Battery bar widget setting: show how many watts are going into the battery while charging")
                        }

                        BarToggle {
                            key: "showBatteryPowerDischarging"
                            text: I18n.trFor("batteryStudio", "Show discharge rate", "Battery bar widget setting: show how many watts the system is drawing from the battery")
                        }

                        ChoiceRow {
                            key: "batteryStyle"
                            width: parent.width
                            paintBackground: false
                            text: I18n.trFor("batteryStudio", "Battery style")
                            model: [I18n.trFor("batteryStudio", "Icon", "battery widget: system battery glyph"), I18n.trFor("batteryStudio", "Solid", "island settings: filled battery meter style"), I18n.trFor("batteryStudio", "Circle", "island settings: circular battery meter style"), I18n.trFor("batteryStudio", "Duo", "battery meter style: open battery arc around the network glyph")]
                        }

                        ChoiceRow {
                            key: "batteryDirection"
                            width: parent.width
                            visible: root.value("batteryStyle") !== "duo"
                            paintBackground: false
                            text: I18n.trFor("batteryStudio", "Direction", "battery bar widget: orientation of the battery glyph")
                            model: [I18n.trFor("batteryStudio", "Horizontal", "battery bar widget direction"), I18n.trFor("batteryStudio", "Vertical", "battery bar widget direction")]
                        }
                    }
                }
            }
        }

        SettingsCard {
            iconName: "web_asset"
            title: I18n.trFor("batteryStudio", "Popout", "battery settings: card title for the battery popout appearance")

            ChoiceRow {
                key: "batteryPopoutColor"
                text: I18n.trFor("batteryStudio", "Color", "battery settings: color of the battery popout")
                model: root.colorLabels
            }

            SettingsToggleRow {
                text: I18n.trFor("batteryStudio", "Compact", "battery settings: switch for the more compact popout look")
                checked: root.value("batteryPopoutCompact")
                onToggled: checked => root.save("batteryPopoutCompact", checked)
            }
        }

        SettingsCard {
            iconName: "battery_full"
            title: I18n.trFor("batteryStudio", "Overview", "battery settings: card title for the popout battery section")
            visible: root.batteryAvailable || (root.value("batteryPopoutDevices") && root.hasDevices)

            SettingsToggleRow {
                text: I18n.trFor("batteryStudio", "Show", "battery settings: show this popout section")
                checked: root.value("batteryPopoutBattery")
                onToggled: checked => root.save("batteryPopoutBattery", checked)
            }

            ChoiceRow {
                key: "batteryPopoutStyle"
                enabled: root.hasHero
                text: I18n.trFor("batteryStudio", "Style", "battery settings: style of the battery popout gauge")
                model: Options.CHOICES.batteryPopoutStyle.map(key => root.styleLabelByKey[key])
            }
        }

        SettingsCard {
            iconName: "analytics"
            title: I18n.trFor("batteryStudio", "Statistics", "battery settings: card title for the popout health, capacity and power stats")
            visible: root.batteryAvailable

            SettingsToggleRow {
                text: I18n.trFor("batteryStudio", "Show", "battery settings: show this popout section")
                enabled: root.value("batteryPopoutBattery")
                checked: root.value("batteryPopoutStats")
                onToggled: checked => root.save("batteryPopoutStats", checked)
            }

            ChoiceRow {
                key: "batteryPopoutDetailsLayout"
                enabled: root.value("batteryPopoutStats") && root.value("batteryPopoutBattery")
                text: I18n.trFor("batteryStudio", "Layout", "battery settings: layout of this popout section")
                model: root.layoutLabels
            }

            SettingsButtonGroupRow {
                id: detailsRow

                text: I18n.trFor("batteryStudio", "Details", "battery settings: which detail tiles the popout shows")
                enabled: root.value("batteryPopoutStats") && root.value("batteryPopoutBattery")
                selectionMode: "multi"
                model: root.detailLabels
                checkEnabled: false
                onSelectionChanged: (index, selected) => root.setDetail(index, selected)

                Binding {
                    target: detailsRow
                    property: "currentSelection"
                    value: root.shownDetailLabels()
                }
            }
        }

        SettingsCard {
            iconName: "speed"
            title: I18n.trFor("batteryStudio", "Power profile", "battery settings: card title for the popout power profile section")
            visible: PowerProfileWatcher.available

            SettingsToggleRow {
                text: I18n.trFor("batteryStudio", "Show", "battery settings: show this popout section")
                checked: root.value("batteryPopoutPower")
                onToggled: checked => root.save("batteryPopoutPower", checked)
            }

            ChoiceRow {
                key: "batteryPopoutPowerStyle"
                enabled: root.value("batteryPopoutPower")
                text: I18n.trFor("batteryStudio", "Style", "battery settings: style of the popout power profile section")
                model: [I18n.trFor("batteryStudio", "Circle", "battery settings: popout power profile style option"), I18n.trFor("batteryStudio", "Segments", "battery settings: popout power profile style option"), I18n.trFor("batteryStudio", "Buttons", "battery settings: popout power profile style option"), I18n.trFor("batteryStudio", "Slider", "battery settings: popout power profile style option")]
            }
        }

        SettingsCard {
            iconName: "devices"
            title: I18n.trFor("batteryStudio", "Devices", "battery settings: card title for the popout devices section")

            SettingsToggleRow {
                text: I18n.trFor("batteryStudio", "Show", "battery settings: show this popout section")
                checked: root.value("batteryPopoutDevices")
                onToggled: checked => root.save("batteryPopoutDevices", checked)
            }

            ChoiceRow {
                key: "batteryPopoutDevicesLayout"
                enabled: root.value("batteryPopoutDevices")
                text: I18n.trFor("batteryStudio", "Layout", "battery settings: layout of this popout section")
                model: root.deviceLayoutLabels
            }
        }
    }
}
