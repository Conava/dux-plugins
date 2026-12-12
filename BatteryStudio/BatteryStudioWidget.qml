pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import qs.Common
import qs.DCommon.Widgets
import qs.Modules.DBar
import qs.Modules.Plugins
import qs.Services
import "BatteryDevices.js" as BatteryDevices
import "Contrast.js" as Contrast
import "Options.js" as Options

PluginComponent {
    id: root

    property var popoutService: null

    // The daemon can load after the widget, so every read of it is guarded.
    readonly property var service: pluginService?.pluginDaemonInstances[pluginId] ?? null
    readonly property var options: Options.resolve(pluginData)

    readonly property bool batteryAvailable: service?.batteryAvailable ?? false
    readonly property bool pluggedIn: service?.pluggedIn ?? false
    readonly property bool charging: service?.charging ?? false
    readonly property bool showPercent: options.showBatteryPercent && !(options.showBatteryPercentOnlyOnBattery && pluggedIn)
    readonly property string batteryStyle: options.batteryStyle
    readonly property bool pillStyle: batteryStyle !== "icon"
    readonly property string meterStyle: {
        switch (batteryStyle) {
        case "circle":
            return "arc";
        case "duo":
            return "duo";
        default:
            return "solid";
        }
    }
    readonly property string colorMode: options.batteryColorMode
    readonly property string batteryDirection: options.batteryDirection
    readonly property string batterySeparator: options.batterySeparator
    readonly property var entries: service ? service.barEntries(options.batteryDevices) : []
    readonly property var renderEntries: entries.filter(item => item.kind === "system" || item.entry.icon || item.entry.percent)
    readonly property bool shouldHide: renderEntries.length === 0
    readonly property bool percentInMeter: batteryStyle === "solid" && batteryDirection === "horizontal" && !isVertical
    // A solid meter running across the bar shrinks to fit; upright in a horizontal bar it matches the icon height.
    readonly property bool meterAcross: batteryStyle === "solid" && (batteryDirection === "vertical") !== isVertical
    readonly property bool meterUpright: meterAcross && !isVertical
    readonly property bool percentVisible: showPercent && (service?.hasReading ?? false)
    readonly property bool showPower: charging ? options.showBatteryPowerCharging : options.showBatteryPowerDischarging
    readonly property bool critical: (service?.criticalAnimation ?? false) && (service?.critical ?? false) && !charging
    readonly property bool noBackground: barConfig?.noBackground ?? false
    readonly property real glyphSize: isVertical ? iconSizeLarge : iconSize
    readonly property real meterRoom: widgetThickness - Theme.spacingXS
    readonly property bool wheelActive: options.scrollEnabled && BrightnessService.brightnessAvailable

    property real criticalPulse: 0
    property int criticalTick: 0
    property real touchpadAccumulator: 0

    // Stepped on purpose: an Animation repaints the bar at the full refresh rate.
    Timer {
        interval: Timing.slowTick
        repeat: true
        running: root.critical && root.surfaceLive && !Theme.reduceMotion
        onRunningChanged: {
            root.criticalTick = 0;
            root.criticalPulse = 0;
        }
        onTriggered: {
            root.criticalTick = (root.criticalTick + 1) % 40;
            root.criticalPulse = 1 - Math.abs(20 - root.criticalTick) / 20;
        }
    }

    // Signed charge/discharge rate, e.g. "+45W" while charging, "-8.4W" while
    // draining. Empty (and therefore hidden) whenever the battery is idle.
    readonly property string batteryPowerText: showPower && service ? service.powerRate(false) : ""
    readonly property string verticalBatteryPowerText: showPower && service ? service.powerRate(true) : ""

    readonly property string batteryTimeText: {
        if (!service || (options.showBatteryTimeOnlyOnBattery && pluggedIn))
            return "";
        return service.timeRemaining();
    }

    readonly property string verticalBatteryTimeText: {
        if (!batteryTimeText)
            return "";

        let hours = 0;
        let minutes = 0;

        const hourMatch = batteryTimeText.match(/(\d+)h/);
        const minMatch = batteryTimeText.match(/(\d+)m/);

        if (hourMatch) {
            hours = parseInt(hourMatch[1], 10);
        }
        if (minMatch) {
            minutes = parseInt(minMatch[1], 10);
        }

        const hoursStr = hours < 10 ? "0" + hours : hours.toString();
        const minutesStr = minutes < 10 ? "0" + minutes : minutes.toString();

        return `${hoursStr}\n${minutesStr}`;
    }

    readonly property bool sidePercentShown: percentVisible && !(pillStyle && percentInMeter)

    readonly property string horizontalSideText: {
        const parts = [];
        const percent = sidePercentShown;
        if (percent) {
            parts.push(`${service.displayLevelText}%`);
        }
        if (options.showBatteryTime && batteryTimeText) {
            parts.push(percent ? `(${batteryTimeText})` : batteryTimeText);
        }
        if (batteryPowerText) {
            parts.push(batteryPowerText);
        }
        return parts.join(" ");
    }

    readonly property string verticalDisplayText: {
        const lines = [];
        if (sidePercentShown) {
            lines.push(service.displayLevelText);
        }
        if (options.showBatteryTime && batteryTimeText) {
            lines.push(verticalBatteryTimeText);
        }
        if (verticalBatteryPowerText) {
            lines.push(verticalBatteryPowerText);
        }
        return lines.join("\n");
    }

    readonly property string accessibleName: renderEntries.map(item => {
        const label = item.kind === "system" ? I18n.trFor("batteryStudio", "Battery", "battery bar widget: the laptop battery entry") : service.devices.find(dev => dev.key === item.id)?.name ?? "";
        return item.unknown ? label : `${label} ${item.percentage}%`;
    }).join(", ")

    // Colors follow the real level, not the charge-limit scaled one.
    function entryColor(item, neutral) {
        if (!service)
            return neutral;
        const percentage = item.kind === "system" ? service.level : item.percentage;
        return service.colorFor(colorMode, percentage, item.charging, neutral, item.kind === "system" && service.pluggedIn);
    }

    // With no entries the host pill would still show its padding and background, so the widget hides instead.
    onShouldHideChanged: {
        if (shouldHide)
            setVisibilityOverride(false);
        else
            clearVisibilityOverride();
    }

    Component.onCompleted: {
        if (shouldHide)
            setVisibilityOverride(false);
    }

    function handleBatteryWheel(wheel) {
        if (!root.wheelActive || isHorizontalWheel(wheel)) {
            wheel.accepted = false;
            return;
        }

        const delta = wheel.angleDelta.y;
        if (delta === 0) {
            if (wheel.phase === Qt.ScrollEnd)
                touchpadAccumulator = 0;
            wheel.accepted = false;
            return;
        }

        wheel.accepted = true;
        const isTouchpad = isTouchpadWheel(wheel);
        if (isTouchpad && wheel.phase === Qt.ScrollBegin)
            touchpadAccumulator = 0;
        const res = stepAccumulator(touchpadAccumulator, delta, isTouchpad ? 100 : 120);
        touchpadAccumulator = res.remainder;
        if (res.units <= 0)
            return;
        const step = isTouchpad ? res.units : Math.max(1, root.barConfig?.scrollBrightnessStep ?? 5) * res.units;
        BrightnessService.adjustScreenBrightness(root.parentScreen, step, res.sign);
    }

    // Qt Wayland sends scroll phases only for touchpads (the finger axis source).
    function isTouchpadWheel(wheel) {
        if (wheel.phase === Qt.NoScrollPhase)
            return false;
        return wheel.pixelDelta.x !== 0 || wheel.pixelDelta.y !== 0;
    }

    function isHorizontalWheel(wheel) {
        if (wheel.modifiers & Qt.ShiftModifier)
            return true;
        return Math.abs(wheel.angleDelta.x) > Math.abs(wheel.angleDelta.y);
    }

    // Adds delta to what is left from earlier events and returns the whole steps of threshold it covers.
    // A change of direction drops the leftover.
    function stepAccumulator(accumulated, delta, threshold) {
        const base = (accumulated * delta) < 0 ? 0 : accumulated;
        const next = base + delta;
        const units = Math.trunc(Math.abs(next) / threshold);
        if (units <= 0)
            return {
                "remainder": next,
                "units": 0,
                "sign": 0
            };
        const sign = next > 0 ? 1 : -1;
        return {
            "remainder": next - sign * units * threshold,
            "units": units,
            "sign": sign
        };
    }

    pillWheelAction: wheelActive ? (wheel => root.handleBatteryWheel(wheel)) : null

    pillRightClickAction: () => {
        if (PowerProfileWatcher.available)
            PowerProfileWatcher.cycleProfile();
        else
            ToastService.showError(I18n.trFor("batteryStudio", "power-profiles-daemon not available"));
    }

    popoutWidth: Math.min(Theme.iconButtonSize * 11, (parentScreen?.width ?? Screen.width) - Theme.spacingL * 2)
    popoutContent: Component {
        StudioPopout {
            service: root.service
            options: root.options
            maxHeight: Math.max(0, (root.parentScreen?.height ?? Screen.height) - root.barThickness - Theme.spacingXL * 2 - PopoutMetrics.contentPadding * 2)
        }
    }

    horizontalBarPill: pill
    verticalBarPill: pill

    Component {
        id: pill

        Item {
            implicitWidth: layout.implicitWidth
            implicitHeight: layout.implicitHeight

            Accessible.role: Accessible.Button
            Accessible.name: root.accessibleName
            Accessible.onPressAction: root.triggerPopout()

            Grid {
                id: layout
                anchors.centerIn: parent
                columns: root.isVertical ? 1 : Math.max(1, entryRepeater.count)
                spacing: BarMetrics.pillEntryGap
                horizontalItemAlignment: Grid.AlignHCenter
                verticalItemAlignment: Grid.AlignVCenter

                Repeater {
                    id: entryRepeater
                    model: ScriptModel {
                        objectProp: "id"
                        values: root.renderEntries
                    }

                    delegate: Grid {
                        id: slot

                        required property var modelData
                        required property int index
                        readonly property bool isSystem: modelData.kind === "system"
                        readonly property bool systemMeter: isSystem && root.pillStyle && root.batteryAvailable
                        readonly property bool showSeparator: index > 0 && (root.batterySeparator === "line" || root.batterySeparator === "dot")
                        readonly property string systemIconName: {
                            if (!root.batteryAvailable)
                                return "power";
                            if (modelData.low && !modelData.charging)
                                return "battery_alert";
                            return root.service.iconName;
                        }
                        readonly property string deviceText: {
                            if (isSystem || !modelData.entry.percent)
                                return "";
                            if (modelData.unknown)
                                return "–";
                            return root.isVertical ? String(modelData.percentage) : `${modelData.percentage}%`;
                        }
                        // Pulses from the error color to the plain widget color, since the normal color is already red at a critical level in most modes.
                        readonly property color iconColor: {
                            if (isSystem && root.critical)
                                return Contrast.mix(Theme.error, Theme.widgetIconColor, root.criticalPulse);
                            return root.entryColor(modelData, Theme.widgetIconColor);
                        }
                        readonly property color textColor: {
                            if (isSystem && root.critical)
                                return Contrast.mix(Theme.error, Theme.widgetTextColor, root.criticalPulse);
                            return (root.colorMode === "primary" || root.colorMode === "lowcharging") && modelData.low ? Theme.error : Theme.widgetTextColor;
                        }
                        readonly property string shownText: {
                            if (!isSystem)
                                return deviceText;
                            if (!root.batteryAvailable)
                                return "";
                            return root.isVertical ? root.verticalDisplayText : root.horizontalSideText;
                        }

                        readonly property int partColumns: Math.max(1, (isSystem || modelData.entry.icon ? 1 : 0) + (shownText !== "" ? 1 : 0))

                        // A Grid counts spacing for every column, so columns follow what is actually shown.
                        columns: root.isVertical ? 1 : (showSeparator ? 2 : 1)
                        spacing: BarMetrics.pillEntryGap
                        horizontalItemAlignment: Grid.AlignHCenter
                        verticalItemAlignment: Grid.AlignVCenter

                        StudioSeparator {
                            visible: slot.showSeparator
                            dot: root.batterySeparator !== "line"
                            vertical: root.isVertical
                        }

                        Grid {
                            columns: root.isVertical ? 1 : slot.partColumns
                            spacing: root.isVertical || root.noBackground ? Theme.spacingXXS / 2 : Theme.spacingXXS
                            horizontalItemAlignment: Grid.AlignHCenter
                            verticalItemAlignment: Grid.AlignVCenter

                            Loader {
                                active: slot.isSystem && !slot.systemMeter
                                visible: active
                                sourceComponent: DIcon {
                                    name: slot.systemIconName
                                    rotation: root.batteryAvailable && root.batteryDirection === "horizontal" ? 90 : 0
                                    size: root.glyphSize
                                    color: slot.iconColor
                                }
                            }

                            Loader {
                                active: slot.systemMeter
                                visible: active
                                sourceComponent: StudioMeter {
                                    service: root.service
                                    meterStyle: root.meterStyle
                                    vertical: root.batteryDirection === "vertical"
                                    singleTextColor: true
                                    showNumber: root.percentVisible && root.percentInMeter
                                    colorMode: root.colorMode
                                    neutralColor: Theme.widgetIconColor
                                    colorOverride: root.critical ? slot.iconColor : "transparent"
                                    maxDiameter: root.meterRoom
                                    maxLength: root.meterAcross ? (root.meterUpright ? Math.min(root.glyphSize, root.meterRoom) : root.meterRoom) : 0
                                    thickness: root.glyphSize
                                    fontSize: root.textSize
                                }
                            }

                            Loader {
                                active: !slot.isSystem && slot.modelData.entry.icon
                                visible: active
                                sourceComponent: StudioDeviceIcon {
                                    iconName: slot.modelData.iconName
                                    size: root.glyphSize
                                    color: slot.iconColor
                                    badgeName: BatteryDevices.badgeFor(slot.modelData)
                                    cutWidth: root.noBackground ? 0 : Theme.outlineWidth
                                    cutColor: root.noBackground ? "transparent" : BarMetrics.widgetFill(root.barConfig)
                                }
                            }

                            Loader {
                                active: slot.shownText !== ""
                                visible: active
                                sourceComponent: NumericText {
                                    width: root.isVertical ? implicitWidth : reservedWidth
                                    text: slot.shownText
                                    font.pixelSize: root.textSize
                                    color: slot.textColor
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
