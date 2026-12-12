import assert from "node:assert/strict";
import test from "node:test";
import { loadScript } from "./qml-script.mjs";

const options = loadScript(new URL("../Options.js", import.meta.url));

const plain = (value) => JSON.parse(JSON.stringify(value));

// Qt hands saved lists back as list wrappers, which Array.isArray rejects.
function qtList(items) {
    const list = { length: items.length };
    items.forEach((item, index) => list[index] = item);
    return list;
}

test("invalid option values fall back to the defaults", () => {
    const resolved = options.resolve({ batteryStyle: "ring", batterySeparator: "separate", showBatteryTime: "yes" });
    assert.equal(resolved.batteryStyle, "solid");
    assert.equal(resolved.batterySeparator, "gap");
    assert.equal(resolved.showBatteryTime, false);
});

test("valid option values are kept", () => {
    const resolved = options.resolve({ batteryStyle: "duo", batterySeparator: "dot", showBatteryTime: true, batteryPopoutColor: "level", batteryPopoutDevicesLayout: "chips" });
    assert.equal(resolved.batteryStyle, "duo");
    assert.equal(resolved.batterySeparator, "dot");
    assert.equal(resolved.showBatteryTime, true);
    assert.equal(resolved.batteryPopoutColor, "level");
    assert.equal(resolved.batteryPopoutDevicesLayout, "chips");
    // "bars" only exists for devices, not for details.
    assert.equal(options.value({ batteryPopoutDetailsLayout: "bars" }, "batteryPopoutDetailsLayout"), "compact");
});

test("details keep only known keys in canonical order", () => {
    assert.deepEqual(plain(options.value({ batteryPopoutDetails: ["power", "bogus", "health"] }, "batteryPopoutDetails")), ["health", "power"]);
    assert.deepEqual(plain(options.value({ batteryPopoutDetails: "health" }, "batteryPopoutDetails")), ["health", "capacity", "power"]);
    assert.deepEqual(plain(options.value({ batteryPopoutDetails: [] }, "batteryPopoutDetails")), []);
});

test("a list-like value without Array.isArray is accepted", () => {
    const devices = [{ id: "5:MX:0", on: true }, { id: "system", on: false }];
    assert.deepEqual(plain(options.value({ batteryDevices: qtList(devices) }, "batteryDevices")), devices);
    assert.deepEqual(plain(options.value({ batteryPopoutDetails: qtList(["temperature", "health"]) }, "batteryPopoutDetails")), ["health", "temperature"]);
    assert.deepEqual(plain(options.value({ batteryDevices: { id: "system" } }, "batteryDevices")), [{ id: "system", on: true }]);
});

test("resolve(null) returns every default", () => {
    const expected = {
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
    assert.deepEqual(plain(options.resolve(null)), expected);
    assert.deepEqual(plain(options.resolve(undefined)), expected);
});

test("resolved lists are copies, so editing them leaves the defaults alone", () => {
    const resolved = options.resolve({});
    resolved.batteryDevices.push({ id: "5:MX:0" });
    resolved.batteryPopoutDetails.length = 0;
    assert.deepEqual(plain(options.DEFAULTS.batteryDevices), [{ id: "system", on: true }]);
    assert.deepEqual(plain(options.DEFAULTS.batteryPopoutDetails), ["health", "capacity", "power"]);
});
