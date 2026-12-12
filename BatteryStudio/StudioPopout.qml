pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Services.UPower
import qs.Common
import qs.Modules.Settings.Widgets
import qs.Services
import qs.DCommon.Widgets
import "Options.js" as Options

Item {
    id: root

    property var service: null
    property var options: null
    // The content scrolls once it is taller than this.
    property real maxHeight: 0
    // Both are set by the plugin popout that hosts this content.
    property var closePopout: null
    property var parentPopout: null

    readonly property bool active: parentPopout?.shouldBeVisible ?? false
    readonly property bool showEdit: true
    readonly property StudioMetrics metrics: popoutMetrics

    readonly property var opt: root.options ?? Options.DEFAULTS
    readonly property bool batteryAvailable: root.service?.batteryAvailable ?? false
    readonly property bool hasReading: root.service?.hasReading ?? false
    readonly property bool charging: root.service?.charging ?? false
    readonly property real signedRate: root.service?.signedRate ?? 0

    property var heldService: null
    readonly property var detailKeys: Array.from(root.opt.batteryPopoutDetails ?? [])
    readonly property bool multipleBatteries: !(root.service?.usePreferred ?? true) && (root.service?.batteries?.length ?? 0) > 1
    readonly property bool showBattery: root.opt.batteryPopoutBattery && root.batteryAvailable
    readonly property var stats: {
        const values = [];
        const health = parseInt(root.service?.health ?? "");
        if (isFinite(health) && health > 0)
            values.push({
                key: "health",
                label: I18n.trFor("batteryStudio", "Health"),
                value: root.formatPercent(health),
                icon: "ecg_heart",
                ratio: health / 100,
                bad: health < 80
            });
        const temperature = root.service?.temperature ?? 0;
        if (temperature > 0)
            values.push({
                key: "temperature",
                label: I18n.trFor("batteryStudio", "Temperature", "battery temperature"),
                value: Math.round(temperature) + "°C",
                icon: "device_thermostat",
                ratio: -1,
                bad: false
            });
        const capacity = root.service?.capacity ?? 0;
        if (capacity > 0)
            values.push({
                key: "capacity",
                label: I18n.trFor("batteryStudio", "Capacity", "battery energy capacity stat label"),
                value: root.formatCapacity(capacity),
                icon: "battery_full",
                ratio: -1,
                bad: false
            });
        if (root.powerRate(true) !== "")
            values.push({
                key: "power",
                label: I18n.trFor("batteryStudio", "Power", "battery stat label, charge or discharge rate in watts"),
                value: root.powerRate(true),
                reserve: "+88.8 W",
                icon: "electrical_services",
                ratio: -1,
                bad: false
            });
        return values;
    }
    readonly property var shownStats: {
        const keys = root.detailKeys;
        if (!root.statsEnabled || !root.showBattery || !root.hasReading)
            return [];
        return root.stats.filter(stat => keys.indexOf(stat.key) >= 0);
    }
    readonly property bool levelLow: root.service?.low ?? false
    readonly property string timeInfo: {
        const time = root.service?.timeRemaining() ?? "";
        if (time === "")
            return "";
        const estimated = root.service.estimatedTime();
        return estimated ? `${time} (${estimated})` : time;
    }
    readonly property real chargeLimit: {
        const limit = root.service?.chargeLimit ?? 100;
        return !(root.service?.scaleToChargeLimit ?? false) && limit > 0 && limit < 100 ? limit : 100;
    }
    readonly property var deviceList: root.opt.batteryPopoutDevices ? (root.service?.devices ?? []) : []
    readonly property var heroDevice: root.hasHero && !root.batteryAvailable ? (root.service?.lowestDevice ?? null) : null
    readonly property var listedDevices: root.heroDevice ? root.deviceList.filter(device => device.key !== root.heroDevice.key) : root.deviceList
    readonly property bool hasHero: root.opt.batteryPopoutBattery && (root.batteryAvailable || (root.opt.batteryPopoutDevices && (root.service?.hasDevices ?? false)))
    readonly property bool showPower: root.opt.batteryPopoutPower && PowerProfileWatcher.available
    readonly property string style: root.opt.batteryPopoutStyle
    readonly property bool plainHero: root.style === "line" && root.metrics.compact
    readonly property bool heroCard: root.hasHero && !root.plainHero
    // Hidden until a device is listed during this open, so a laptop without peripherals gets no empty section
    property bool devicesSeen: false
    readonly property bool showDevices: root.devicesSeen && root.opt.batteryPopoutDevices
    readonly property bool statsEnabled: root.opt.batteryPopoutStats
    readonly property bool factsBeside: root.showBattery && root.statsEnabled && root.style === "ring" && root.opt.batteryPopoutDetailsLayout === "list" && !root.metrics.compact
    readonly property var statsModel: root.factsBeside ? [] : root.shownStats
    readonly property bool hasStats: root.statsModel.length > 0
    readonly property bool showGroup: root.showPower || root.hasStats
    readonly property var heroSource: {
        if (root.showBattery) {
            const unknown = !root.hasReading;
            return {
                status: root.service?.status ?? "",
                time: root.timeInfo,
                percentage: root.service?.displayLevel ?? 0,
                level: root.service?.level ?? 0,
                unknown: unknown,
                charging: root.charging,
                pluggedIn: root.service?.pluggedIn ?? false,
                limit: root.chargeLimit,
                icon: unknown ? "battery_unknown" : root.charging ? "bolt" : root.levelLow ? "battery_alert" : (root.service?.iconName ?? ""),
                rate: root.powerRate(false)
            };
        }
        const device = root.heroDevice;
        if (!device)
            return {};
        return {
            status: device.name,
            time: device.charging ? I18n.trFor("batteryStudio", "Charging", "battery status") : device.low ? I18n.trFor("batteryStudio", "Low Battery", "device battery state") : "",
            percentage: device.percentage,
            unknown: device.unknown,
            charging: device.charging,
            limit: 100,
            icon: device.icon,
            rate: ""
        };
    }
    readonly property var heroFacts: {
        const facts = [];
        if ((root.heroSource.time ?? "") !== "")
            facts.push({
                icon: root.showBattery ? "schedule" : root.heroSource.charging ? "bolt" : "battery_alert",
                value: root.heroSource.time
            });
        if (root.showBattery)
            root.shownStats.forEach(stat => facts.push({
                    icon: stat.icon,
                    value: stat.value
                }));
        return facts;
    }

    implicitHeight: root.maxHeight > 0 ? Math.min(contentColumn.implicitHeight, root.maxHeight) : contentColumn.implicitHeight
    LayoutMirroring.enabled: I18n.isRtl
    LayoutMirroring.childrenInherit: true

    StudioMetrics {
        id: popoutMetrics
        compact: root.opt.batteryPopoutCompact
        colorMode: root.opt.batteryPopoutColor
    }

    readonly property bool wantsTemperature: root.active && root.showBattery && root.statsEnabled && root.detailKeys.indexOf("temperature") >= 0

    // Held on the service it was taken from, so a replaced daemon still gets its ref back.
    function syncTemperatureRef() {
        const wanted = root.wantsTemperature ? root.service : null;
        if (wanted === root.heldService)
            return;
        root.heldService?.removeTemperatureRef();
        root.heldService = wanted;
        root.heldService?.addTemperatureRef();
    }

    onWantsTemperatureChanged: syncTemperatureRef()
    onServiceChanged: syncTemperatureRef()
    onListedDevicesChanged: {
        if (active && listedDevices.length > 0)
            devicesSeen = true;
    }
    onActiveChanged: {
        if (!active)
            return;
        devicesSeen = listedDevices.length > 0;
        focusTimer.restart();
    }
    Component.onCompleted: {
        syncTemperatureRef();
        devicesSeen = active && listedDevices.length > 0;
    }
    Component.onDestruction: root.heldService?.removeTemperatureRef()
    Keys.onEscapePressed: event => {
        root.dismiss();
        event.accepted = true;
    }

    function dismiss() {
        if (root.closePopout)
            root.closePopout();
    }

    function openSettings() {
        PopoutService.openSettingsWithTab("battery");
        root.dismiss();
    }

    function openWidgetSettings() {
        PopoutService.openSettingsWithTab(SettingsTabs.pluginPrefix + "batteryStudio");
        root.dismiss();
    }

    function formatPercent(value) {
        return Math.round(value) + "%";
    }

    function powerRate(signed) {
        const rate = root.signedRate;
        if (Math.abs(rate) <= 0.05)
            return "";
        return (signed && rate > 0 ? "+" : "") + (signed ? rate : Math.abs(rate)).toFixed(1) + " W";
    }

    function formatCapacity(value) {
        return value > 0 ? value.toFixed(1) + " Wh" : I18n.trFor("batteryStudio", "Unknown");
    }

    // "" when the battery gives no usable estimate.
    function deviceTime(device) {
        let time = 0;
        switch (device.state) {
        case UPowerDeviceState.Charging:
            time = device.timeToFull;
            break;
        case UPowerDeviceState.Discharging:
            time = device.timeToEmpty > 0 ? device.timeToEmpty : device.changeRate > 0 ? 3600 * device.energy / device.changeRate : 0;
            break;
        }
        if (!isFinite(time) || time <= 0 || time > 86400)
            return "";
        return root.service?.duration(time) ?? "";
    }

    function deviceDetails(device) {
        const values = [];
        if (device.healthSupported && device.healthPercentage > 0)
            values.push({
                label: I18n.trFor("batteryStudio", "Health"),
                value: root.formatPercent(device.healthPercentage),
                color: device.healthPercentage < 80 ? Theme.error : Theme.onSurface
            });
        if (device.energyCapacity > 0)
            values.push({
                label: I18n.trFor("batteryStudio", "Capacity"),
                value: root.formatCapacity(device.energyCapacity),
                color: Theme.onSurface
            });
        const time = root.deviceTime(device);
        if (time !== "")
            values.push({
                label: device.state === UPowerDeviceState.Charging ? I18n.trFor("batteryStudio", "To Full") : I18n.trFor("batteryStudio", "Left"),
                value: time,
                color: Theme.onSurface
            });
        return values;
    }

    Timer {
        id: focusTimer
        interval: 0
        onTriggered: root.forceActiveFocus()
    }

    DFlickable {
        id: flickable
        anchors.fill: parent
        clip: true
        contentHeight: contentColumn.implicitHeight
        readonly property Item focusedItem: root.Window.window?.activeFocusItem ?? null

        onFocusedItemChanged: {
            if (!focusedItem || focusedItem === root || !root.active)
                return;
            let ancestor = focusedItem.parent;
            while (ancestor && ancestor !== contentColumn)
                ancestor = ancestor.parent;
            if (!ancestor)
                return;
            const position = focusedItem.mapToItem(contentItem, 0, 0);
            revealRange(position.y - Theme.spacingS, position.y + focusedItem.height + Theme.spacingS);
        }

        Column {
            id: contentColumn
            width: parent.width
            spacing: root.metrics.sectionGap

            SettingsGroup {
                visible: typeof PowerProfiles !== "undefined" && PowerProfiles.degradationReason !== PerformanceDegradationReason.None
                slotColor: Theme.errorContainer

                SettingsRow {
                    paddingH: root.metrics.warningPaddingH
                    paddingV: root.metrics.warningPaddingV
                    minHeight: root.metrics.warningMinHeight
                    iconName: "warning"
                    iconColor: Theme.onErrorContainer
                    titleColor: Theme.onErrorContainer
                    subtitleColor: Theme.onErrorContainer
                    title: I18n.trFor("batteryStudio", "Power Profile Degradation")
                    subtitle: {
                        if (typeof PowerProfiles === "undefined")
                            return "";
                        switch (PowerProfiles.degradationReason) {
                        case PerformanceDegradationReason.LapDetected:
                            return I18n.trFor("batteryStudio", "Lap detected", "reason for reduced power profile performance");
                        case PerformanceDegradationReason.HighTemperature:
                            return I18n.trFor("batteryStudio", "High temperature", "reason for reduced power profile performance");
                        default:
                            return "";
                        }
                    }
                }
            }

            StudioCard {
                id: stack

                metrics: root.metrics
                framed: true
                width: parent.width
                height: stackColumn.implicitHeight + pad * 2
                visible: root.hasHero || root.showGroup
                restRadius: Theme.cornerRadiusL

                Column {
                    id: stackColumn
                    width: parent.width
                    spacing: root.metrics.sectionGap

                    StudioHero {
                        width: parent.width
                        visible: root.hasHero
                        metrics: root.metrics
                        service: root.service
                        style: root.style
                        compact: root.metrics.compact
                        colorMode: root.metrics.colorMode
                        source: root.heroSource
                        facts: root.heroFacts
                        factsBeside: root.factsBeside
                        active: root.active
                        showEdit: root.showEdit
                        topRadius: Theme.groupedListOuterRadius
                        bottomRadius: root.showGroup ? Theme.groupedListInnerRadius : Theme.groupedListOuterRadius
                        onSettingsRequested: root.openSettings()
                        onEditRequested: root.openWidgetSettings()
                    }

                    Column {
                        id: group
                        width: parent.width
                        spacing: root.metrics.sectionGap
                        visible: root.showGroup

                        StudioPowerProfile {
                            visible: root.showPower
                            metrics: root.metrics
                            style: root.opt.batteryPopoutPowerStyle
                            showHeading: root.opt.batteryPopoutPowerStyle === "slider" || !root.hasHero
                            active: root.active
                            topLeftRadius: root.heroCard ? Theme.groupedListInnerRadius : Theme.groupedListOuterRadius
                            topRightRadius: topLeftRadius
                            bottomLeftRadius: root.hasStats ? Theme.groupedListInnerRadius : Theme.groupedListOuterRadius
                            bottomRightRadius: bottomLeftRadius
                        }

                        StudioStats {
                            width: parent.width
                            metrics: root.metrics
                            layout: root.opt.batteryPopoutDetailsLayout
                            model: root.statsModel
                            active: root.active
                            spread: !root.plainHero
                            topRadius: root.showPower || root.heroCard ? Theme.groupedListInnerRadius : Theme.groupedListOuterRadius
                            bottomRadius: Theme.groupedListOuterRadius
                        }
                    }
                }
            }

            DCollapsibleSection {
                width: parent.width
                visible: root.multipleBatteries && root.showBattery
                title: I18n.trFor("batteryStudio", "Individual Batteries")

                Column {
                    width: parent.width
                    spacing: Theme.spacingS

                    Repeater {
                        model: ScriptModel {
                            values: root.multipleBatteries ? root.service.batteries : []
                        }

                        delegate: DCard {
                            id: deviceCard
                            required property var modelData
                            required property int index
                            width: parent.width
                            height: deviceColumn.implicitHeight + pad * 2
                            restRadius: Theme.cornerRadiusL

                            Column {
                                id: deviceColumn
                                width: parent.width
                                spacing: Theme.spacingS

                                Row {
                                    width: parent.width
                                    spacing: Theme.spacingS

                                    Column {
                                        width: parent.width - (devicePercent.visible ? devicePercent.width + parent.spacing : 0)
                                        spacing: Theme.spacingXXS

                                        StyledText {
                                            width: parent.width
                                            text: deviceCard.modelData.model || I18n.trFor("batteryStudio", "Battery %1", "fallback battery device name, %1 is the battery number").arg(deviceCard.index + 1)
                                            font.pixelSize: Theme.fontSizeMedium
                                            font.weight: Theme.fontWeightMedium
                                            color: Theme.onSurface
                                            wrapMode: Text.WordWrap
                                        }

                                        StyledText {
                                            width: parent.width
                                            text: deviceCard.modelData.nativePath
                                            font.pixelSize: Theme.fontSizeSmall
                                            color: Theme.onSurfaceVariant
                                            elide: Text.ElideMiddle
                                        }
                                    }

                                    StyledText {
                                        id: devicePercent
                                        text: root.formatPercent(deviceCard.modelData.percentage * 100)
                                        visible: deviceCard.modelData.ready && (deviceCard.modelData.percentage > 0 || deviceCard.modelData.state === UPowerDeviceState.Empty)
                                        font.pixelSize: Theme.fontSizeLarge
                                        font.weight: Theme.fontWeightMedium
                                        color: Theme.onSurface
                                        anchors.verticalCenter: parent.verticalCenter
                                    }
                                }

                                StyledText {
                                    width: parent.width
                                    text: root.service?.stateText(deviceCard.modelData.state) ?? ""
                                    font.pixelSize: Theme.fontSizeSmall
                                    color: Theme.primary
                                    wrapMode: Text.WordWrap
                                }

                                Row {
                                    id: deviceDetailsRow
                                    readonly property var values: root.deviceDetails(deviceCard.modelData)
                                    width: parent.width
                                    spacing: Theme.spacingS
                                    visible: values.length > 0

                                    Repeater {
                                        model: deviceDetailsRow.values

                                        DetailValue {
                                            required property var modelData
                                            width: (deviceDetailsRow.width - deviceDetailsRow.spacing * Math.max(0, deviceDetailsRow.values.length - 1)) / Math.max(1, deviceDetailsRow.values.length)
                                            label: modelData.label
                                            value: modelData.value
                                            valueColor: modelData.color
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }

            StudioDeviceList {
                width: parent.width
                visible: root.showDevices
                metrics: root.metrics
                service: root.service
                layout: root.opt.batteryPopoutDevicesLayout
                colorMode: root.metrics.colorMode
                devices: root.listedDevices
            }

            StyledText {
                width: parent.width
                visible: !root.hasHero && !PowerProfileWatcher.available && !root.showDevices
                text: I18n.trFor("batteryStudio", "power-profiles-daemon not available")
                font.pixelSize: Theme.fontSizeSmall
                color: Theme.onSurfaceVariant
                wrapMode: Text.WordWrap
            }

            Item {
                width: parent.width
                height: root.metrics.button
                visible: !root.hasHero

                Row {
                    anchors.horizontalCenter: parent.horizontalCenter
                    spacing: Theme.spacingXS

                    DButton {
                        variant: "text"
                        text: I18n.trFor("batteryStudio", "Settings", "battery popout button that opens the battery settings page")
                        buttonHeight: root.metrics.button
                        onClicked: root.openSettings()
                    }

                    DActionButton {
                        visible: root.showEdit
                        anchors.verticalCenter: parent.verticalCenter
                        iconName: "edit"
                        tooltipText: I18n.trFor("batteryStudio", "Widget settings", "battery popout button that opens the battery widget options")
                        onClicked: root.openWidgetSettings()
                    }
                }
            }
        }
    }

    component DetailValue: Column {
        id: detail
        property string label: ""
        property string value: ""
        property color valueColor: Theme.onSurface
        spacing: Theme.spacingXXS

        StyledText {
            width: parent.width
            text: detail.value
            font.pixelSize: Theme.fontSizeMedium
            font.weight: Theme.fontWeightMedium
            color: detail.valueColor
            wrapMode: Text.Wrap
        }

        StyledText {
            width: parent.width
            text: detail.label
            font.pixelSize: Theme.fontSizeSmall
            color: Theme.onSurfaceVariant
            wrapMode: Text.WordWrap
        }
    }
}
