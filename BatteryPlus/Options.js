.pragma library

// Every setting with its default. A saved value that is not valid (anymore) reads as the default.
var DEFAULTS = {
    batteryStyle: "solid",
    batteryDirection: "horizontal",
    batterySeparator: "gap",
    batteryDevices: [{ id: "system", on: true }],
    showBatteryPercent: true,
    showBatteryPercentOnlyOnBattery: false,
    showBatteryTime: false,
    showBatteryTimeOnlyOnBattery: false,
    showBatteryPowerCharging: false,
    showBatteryPowerDischarging: false,
    scrollEnabled: true,
    batteryColorMode: "lowcharging",

    batteryPopoutColor: "primary",
    batteryPopoutStyle: "ring",
    batteryPopoutCompact: false,
    batteryPopoutBattery: true,
    batteryPopoutStats: true,
    batteryPopoutDetailsLayout: "compact",
    batteryPopoutDetails: ["health", "capacity", "power"],
    batteryPopoutPower: true,
    batteryPopoutPowerStyle: "slider",
    batteryPopoutDevices: true,
    batteryPopoutDevicesLayout: "bars"
};

var COLORS = ["primary", "theme", "lowcharging", "level"];

var CHOICES = {
    batteryStyle: ["icon", "solid", "circle", "duo"],
    batteryDirection: ["horizontal", "vertical"],
    batterySeparator: ["gap", "line", "dot"],
    batteryColorMode: COLORS,
    batteryPopoutColor: COLORS,
    batteryPopoutStyle: ["line", "ring", "card"],
    batteryPopoutDetailsLayout: ["grid", "compact", "chips", "list"],
    batteryPopoutDevicesLayout: ["grid", "compact", "chips", "list", "bars"],
    batteryPopoutPowerStyle: ["circle", "segments", "buttons", "slider"]
};

var DETAILS = ["health", "temperature", "capacity", "power"];

// A list that went through a settings write is a Qt list wrapper, which Array.isArray rejects.
function listOf(raw) {
    if (!raw || typeof raw !== "object" || typeof raw.length !== "number")
        return null;
    return Array.prototype.slice.call(raw);
}

function value(data, key) {
    const fallback = DEFAULTS[key];
    const raw = data ? data[key] : undefined;

    if (CHOICES[key])
        return CHOICES[key].indexOf(raw) >= 0 ? raw : fallback;
    if (typeof fallback === "boolean")
        return typeof raw === "boolean" ? raw : fallback;

    const list = listOf(raw);
    if (key === "batteryPopoutDetails")
        return list ? DETAILS.filter(detail => list.indexOf(detail) >= 0) : fallback.slice();
    if (key === "batteryDevices")
        return list ?? fallback.map(entry => Object.assign({}, entry));
    return fallback;
}

function resolve(data) {
    const out = {};
    for (const key of Object.keys(DEFAULTS))
        out[key] = value(data, key);
    return out;
}
