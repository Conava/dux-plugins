import QtQuick
import Quickshell.Services.UPower
import qs.Common
import qs.Modules.Plugins
import qs.Services
import "BatteryDevices.js" as BatteryDevices

// The one place the bar pill, popout and settings page read battery state from. The system battery comes
// from the shell's BatteryService, so its numbers match the rest of the shell; the connected devices,
// their colors and the bar entries are read here, straight from UPower.
PluginComponent {
    id: root

    property var popoutService: null

    readonly property bool batteryAvailable: BatteryService.batteryAvailable
    readonly property bool hasReading: BatteryService.hasBatteryReading
    readonly property real level: BatteryService.batteryLevel
    readonly property real displayLevel: BatteryService.displayBatteryLevel
    readonly property string displayLevelText: BatteryService.displayBatteryLevelText
    readonly property bool charging: BatteryService.isCharging
    readonly property bool pluggedIn: BatteryService.isPluggedIn
    readonly property bool low: BatteryService.isLowBattery && !charging
    readonly property bool critical: BatteryService.isCriticalBattery
    readonly property string status: BatteryService.batteryStatus
    readonly property string health: BatteryService.batteryHealth
    readonly property real capacity: BatteryService.batteryCapacity
    // Degrees Celsius, 0 when the battery reports none. Only read while a temperature ref is held.
    readonly property real temperature: BatteryService.batteryTemperature
    // Watts, positive while charging.
    readonly property real signedRate: BatteryService.signedChangeRate
    readonly property var batteries: BatteryService.batteries
    readonly property bool usePreferred: BatteryService.usePreferred
    readonly property string iconName: BatteryService.getBatteryIcon()

    readonly property real chargeLimit: SettingsData.batteryChargeLimit
    readonly property bool scaleToChargeLimit: SettingsData.batteryScaleToChargeLimit
    readonly property int lowThreshold: SettingsData.batteryLowThreshold
    readonly property int criticalThreshold: SettingsData.batteryCriticalThreshold
    readonly property bool criticalAnimation: SettingsData.batteryCriticalAnimation

    readonly property var _deviceSource: UPower.devices.values.filter(dev => dev && dev.ready && !dev.isLaptopBattery && deviceIcon(dev.type) !== "")

    readonly property var devices: {
        const keys = BatteryDevices.deviceKeys(_deviceSource.map(dev => ({
                        "type": dev.type,
                        "model": dev.model
                    })));
        return _deviceSource.map((dev, index) => {
            const percentage = Math.round(dev.percentage * 100);
            const charging = dev.state === UPowerDeviceState.Charging;
            return {
                "key": keys[index],
                "name": dev.model || UPowerDeviceType.toString(dev.type),
                "percentage": percentage,
                "type": dev.type,
                "icon": deviceIcon(dev.type),
                "charging": charging,
                "unknown": percentage === 0,
                "low": BatteryDevices.isLow(percentage, charging, root.lowThreshold)
            };
        });
    }
    readonly property bool hasDevices: devices.length > 0
    // The lowest known reading; sleeping devices report 0 and never count as lowest.
    readonly property var lowestDevice: devices.reduce((lowest, dev) => {
        if (dev.unknown)
            return lowest;
        return !lowest || dev.percentage < lowest.percentage ? dev : lowest;
    }, null) ?? devices[0] ?? null

    // On FreeBSD the shell only reads the battery while a ref is held.
    Component.onCompleted: BatteryService.addRef()
    Component.onDestruction: BatteryService.removeRef()

    function timeRemaining() {
        const text = BatteryService.formatTimeRemaining();
        // BatteryService returns an untranslated "Unknown" without an estimate.
        return text === "Unknown" ? "" : text;
    }

    function estimatedTime() {
        return BatteryService.formatEstimatedTime();
    }

    function powerRate(compact) {
        return BatteryService.formatPowerRate(compact);
    }

    function duration(seconds) {
        return BatteryService.formatDuration(seconds);
    }

    function stateText(state) {
        return BatteryService.translateBatteryState(state);
    }

    function addTemperatureRef() {
        BatteryService.addTemperatureRef();
    }

    function removeTemperatureRef() {
        BatteryService.removeTemperatureRef();
    }

    function _rampColor(ramp) {
        switch (ramp) {
        case "critical":
            return BatteryService.levelCriticalColor ?? Theme.error;
        case "warning":
            return Theme.warning;
        case "caution":
            return BatteryService.levelCautionColor ?? Theme.warning;
        default:
            return Theme.success;
        }
    }

    // An unknown reading (0) never counts as low or as a level; `neutral` is what the caller draws for plain text and icons.
    // `pluggedIn` is only passed for the system battery: on AC but not charging it keeps the accent.
    function colorFor(mode, percentage, charging, neutral, pluggedIn) {
        if (!(percentage > 0))
            return mode === "primary" ? Theme.primary : neutral;

        const low = BatteryDevices.isLow(percentage, charging, lowThreshold);

        switch (mode) {
        case "primary":
            return low ? Theme.error : charging ? Theme.success : Theme.primary;
        case "lowcharging":
            return low ? Theme.error : charging ? Theme.success : pluggedIn ? Theme.primary : neutral;
        case "level":
            return _rampColor(BatteryDevices.levelRamp(percentage, charging, lowThreshold, criticalThreshold));
        default:
            return neutral;
        }
    }

    function barEntries(saved) {
        const system = {
            "percentage": displayLevel,
            "charging": charging,
            "low": low,
            "unknown": !hasReading
        };
        return BatteryDevices.resolveBarEntries(saved, system, devices);
    }

    function deviceIcon(type) {
        switch (type) {
        case UPowerDeviceType.BluetoothGeneric:
            return "bluetooth";
        case UPowerDeviceType.Headphones:
            return "headphones";
        case UPowerDeviceType.Headset:
            return "headset_mic";
        case UPowerDeviceType.Speakers:
            return "speaker";
        case UPowerDeviceType.Keyboard:
            return "keyboard";
        case UPowerDeviceType.Mouse:
            return "mouse";
        case UPowerDeviceType.Touchpad:
            return "touchpad_mouse";
        case UPowerDeviceType.Pen:
            return "stylus";
        case UPowerDeviceType.GamingInput:
            return "sports_esports";
        case UPowerDeviceType.Phone:
            return "smartphone";
        case UPowerDeviceType.Tablet:
            return "tablet";
        case UPowerDeviceType.MediaPlayer:
            return "media_output";
        case UPowerDeviceType.Wearable:
            return "watch";
        default:
            return "";
        }
    }
}
