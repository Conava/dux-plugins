pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell
import qs.Common
import qs.DCommon.Widgets
import "BatteryDevices.js" as BatteryDevices
import "Contrast.js" as Contrast

Item {
    id: root

    property StudioMetrics metrics: null
    property var service: null
    property string layout: "bars"
    property string colorMode: "primary"
    property var devices: []

    readonly property var items: Array.isArray(root.devices) ? root.devices : []
    readonly property int count: root.items.length

    readonly property int fadeDuration: Theme.expressiveDurations.expressiveEffects
    readonly property int collapseDuration: Theme.expressiveDurations.expressiveSlowEffects

    // Off until the popout has laid out after opening, so nothing fades in on open.
    readonly property bool open: root.Window.window?.visible ?? false
    property bool settled: false
    readonly property bool animate: root.settled && !Theme.reduceMotion

    implicitHeight: body.implicitHeight
    LayoutMirroring.enabled: I18n.isRtl
    LayoutMirroring.childrenInherit: true

    function settle() {
        root.settled = false;
        if (root.open)
            Qt.callLater(() => root.settled = root.open);
    }

    onOpenChanged: root.settle()
    Component.onCompleted: root.settle()

    function accent(device) {
        return root.service?.colorFor(root.colorMode, device.percentage, device.charging, Theme.surfaceText) ?? Theme.surfaceText;
    }

    function valueColor(device) {
        return device.low && (root.colorMode === "primary" || root.colorMode === "lowcharging") ? Theme.error : Theme.surfaceText;
    }

    function level(device) {
        return device.unknown ? 0 : device.percentage;
    }

    function percentText(device) {
        return device.unknown ? "–" : device.percentage + "%";
    }

    function accessibleName(device) {
        const state = device.charging ? ", " + I18n.trFor("batteryStudio", "Charging", "device battery state") : device.low ? ", " + I18n.trFor("batteryStudio", "Low Battery", "device battery state") : "";
        return device.name + ": " + root.percentText(device) + state;
    }

    Loader {
        id: body
        width: root.width
        sourceComponent: root.count === 0 || root.layout === "bars" ? barsComp : root.layout === "compact" ? tilesComp : root.layout === "chips" ? chipsComp : root.layout === "list" ? rowsComp : gridComp
    }

    component LevelEase: NumberAnimation {
        duration: Theme.expressiveDurations.expressiveSlowEffects
        easing.type: Easing.BezierSpline
        easing.bezierCurve: Theme.expressiveCurves.expressiveSlowEffects
    }

    component DeviceGlyph: StudioDeviceIcon {
        id: glyph

        required property var device
        required property color accent
        property bool badges: true

        iconName: glyph.device.icon
        color: glyph.accent
        badgeName: glyph.badges ? BatteryDevices.badgeFor(glyph.device) : ""
        cutWidth: root.metrics.badgeCut
    }

    component LevelRing: Item {
        id: ring

        required property var device
        required property color accent
        required property color cut
        property real glyphSize: root.metrics.icon

        DCircularWavyProgress {
            anchors.fill: parent
            anchors.margins: Theme.spacingXS
            progress: root.level(ring.device) / 100
            color: ring.accent
            strokeWidth: root.metrics.gaugeStroke
            trackStrokeWidth: root.metrics.gaugeStroke
            gapSize: root.metrics.ringGap
            wavy: root.metrics.waveOn(ring.device.charging, root.level(ring.device))
            waveSpeed: 0

            Behavior on progress {
                enabled: !Theme.reduceMotion
                LevelEase {}
            }
        }

        DeviceGlyph {
            anchors.centerIn: parent
            device: ring.device
            accent: ring.accent
            cutColor: ring.cut
            size: ring.glyphSize
        }
    }

    Component {
        id: gridComp

        Flow {
            spacing: Theme.groupedListGap

            Repeater {
                model: ScriptModel {
                    values: root.items
                    objectProp: "key"
                }

                delegate: StudioTile {
                    id: tile

                    required property var modelData
                    required index

                    metrics: root.metrics
                    count: root.count
                    label: tile.modelData.name
                    value: root.percentText(tile.modelData)
                    valueColor: root.valueColor(tile.modelData)
                    Accessible.name: root.accessibleName(tile.modelData)

                    leading: DeviceGlyph {
                        device: tile.modelData
                        accent: root.accent(tile.modelData)
                        cutColor: tile.color
                        size: root.metrics.iconLarge
                    }
                }
            }
        }
    }

    Component {
        id: tilesComp

        Flow {
            spacing: Theme.groupedListGap

            Repeater {
                model: ScriptModel {
                    values: root.items
                    objectProp: "key"
                }

                delegate: StudioTile {
                    id: tile

                    required property var modelData
                    required index

                    metrics: root.metrics
                    count: root.count
                    columns: root.count <= root.metrics.deviceTileColumns ? Math.max(1, root.count) : root.metrics.tileColumns
                    label: tile.modelData.name
                    value: root.percentText(tile.modelData)
                    valueColor: root.valueColor(tile.modelData)
                    Accessible.name: root.accessibleName(tile.modelData)

                    leading: LevelRing {
                        width: root.metrics.compactRing
                        height: width
                        device: tile.modelData
                        accent: root.accent(tile.modelData)
                        cut: tile.color
                        glyphSize: root.metrics.compactGlyph
                    }
                }
            }
        }
    }

    Component {
        id: chipsComp

        DCard {
            height: chipFlow.implicitHeight + pad * 2
            pad: root.metrics.pad
            restRadius: Theme.groupedListOuterRadius

            StudioChipFlow {
                id: chipFlow
                width: parent.width
                model: ScriptModel {
                    values: root.items
                    objectProp: "key"
                }

                delegate: StudioChip {
                    id: chip

                    metrics: root.metrics

                    maximumWidth: chipFlow.chipMaxWidth

                    required property var modelData

                    value: root.percentText(chip.modelData)
                    valueColor: root.valueColor(chip.modelData)
                    Accessible.name: root.accessibleName(chip.modelData)

                    leading: DeviceGlyph {
                        device: chip.modelData
                        accent: root.accent(chip.modelData)
                        cutColor: chip.color
                        size: root.metrics.compactGlyph
                    }
                }
            }
        }
    }

    Component {
        id: rowsComp

        Column {
            id: rows

            spacing: Theme.groupedListGap

            Repeater {
                model: ScriptModel {
                    values: root.items
                    objectProp: "key"
                }

                delegate: DCard {
                    id: row

                    required property var modelData
                    required property int index
                    readonly property color accent: root.accent(row.modelData)
                    readonly property var radii: root.metrics.cornerRadii(row.index, root.count, 1, Theme.groupedListOuterRadius, Theme.groupedListOuterRadius)
                    readonly property int levelValue: root.level(row.modelData)

                    width: rows.width
                    height: Math.max(root.metrics.row, rowContent.implicitHeight + Theme.spacingXS * 2)
                    pad: root.metrics.innerGap
                    restRadius: Theme.groupedListInnerRadius
                    topLeftRadius: row.radii.topLeft
                    topRightRadius: row.radii.topRight
                    bottomLeftRadius: row.radii.bottomLeft
                    bottomRightRadius: row.radii.bottomRight
                    Accessible.role: Accessible.StaticText
                    Accessible.name: root.accessibleName(row.modelData)

                    Row {
                        id: rowContent
                        width: parent.width
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: root.metrics.innerGap

                        DeviceGlyph {
                            id: rowGlyph
                            anchors.verticalCenter: parent.verticalCenter
                            device: row.modelData
                            accent: row.accent
                            cutColor: row.color
                            size: root.metrics.icon
                        }

                        Column {
                            width: parent.width - rowPercent.implicitWidth - rowGlyph.implicitWidth - parent.spacing * 2
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: Theme.spacingXS

                            StudioLabel {
                                width: parent.width
                                text: row.modelData.name
                                font.pixelSize: root.metrics.labelFont
                                font.weight: Theme.fontWeightMedium
                                color: Theme.surfaceText
                            }

                            M3WaveProgress {
                                width: parent.width
                                height: root.metrics.barStroke + Theme.spacingS
                                value: row.levelValue / 100
                                lineWidth: root.metrics.barStroke
                                wavelength: root.metrics.wavelength
                                amp: root.metrics.waveAmpThin
                                isPlaying: root.metrics.waveOn(row.modelData.charging, row.levelValue)
                                fillColor: row.accent
                                trackColor: Theme.surfaceContainerHighest
                                trackGap: root.metrics.trackGap
                                roundEnds: true
                                showPlayhead: false
                                showStopDot: true
                                mirrored: I18n.isRtl

                                Behavior on value {
                                    enabled: !Theme.reduceMotion
                                    LevelEase {}
                                }
                            }
                        }

                        StyledText {
                            id: rowPercent
                            anchors.verticalCenter: parent.verticalCenter
                            text: root.percentText(row.modelData)
                            font.pixelSize: root.metrics.labelFont
                            font.weight: Theme.fontWeightMedium
                            font.features: {
                                "tnum": 1
                            }
                            color: root.valueColor(row.modelData)
                        }
                    }
                }
            }
        }
    }

    // Removed rows fade out before the list collapses; added rows fade in while it grows.
    Component {
        id: barsComp

        DCard {
            id: barsBox

            readonly property real targetHeight: pad * 2 + (root.count > 0 ? barList.contentHeight : root.metrics.row)
            property real shownHeight: 0
            property bool shrinking: false

            implicitHeight: barsBox.shownHeight
            pad: Theme.spacingS
            restRadius: Theme.groupedListOuterRadius
            Component.onCompleted: barsBox.shownHeight = barsBox.targetHeight
            onTargetHeightChanged: {
                barsBox.shrinking = barsBox.targetHeight < barsBox.shownHeight;
                barsBox.shownHeight = barsBox.targetHeight;
            }

            // Growth is left to the popout's own resize, so the window is at its new size while added rows fade in.
            Behavior on shownHeight {
                enabled: root.animate && barsBox.shrinking
                SequentialAnimation {
                    PauseAnimation {
                        duration: root.fadeDuration
                    }
                    LevelEase {
                        duration: root.collapseDuration
                    }
                }
            }

            Item {
                width: parent.width
                height: root.metrics.row
                visible: root.count === 0
                opacity: root.count === 0 ? 1 : 0
                Accessible.role: Accessible.StaticText
                Accessible.name: emptyText.text

                Behavior on opacity {
                    enabled: root.animate
                    SequentialAnimation {
                        PauseAnimation {
                            duration: root.fadeDuration + root.collapseDuration
                        }
                        NumberAnimation {
                            duration: root.fadeDuration
                        }
                    }
                }

                Row {
                    anchors.centerIn: parent
                    spacing: Theme.spacingS

                    DIcon {
                        anchors.verticalCenter: parent.verticalCenter
                        name: "devices_off"
                        size: Theme.iconSizeSmall
                        color: Theme.onSurfaceVariant
                    }

                    StyledText {
                        id: emptyText
                        anchors.verticalCenter: parent.verticalCenter
                        text: I18n.trFor("batteryStudio", "No devices", "battery popout: no connected peripherals")
                        font.pixelSize: Theme.fontSizeSmall
                        color: Theme.onSurfaceVariant
                    }
                }
            }

            DListView {
                id: barList

                // A removed row only fades while it is still inside the view, so the view keeps the old height until the collapse.
                width: parent.width
                height: Math.max(barList.contentHeight, barsBox.shownHeight - barsBox.pad * 2)
                interactive: false
                wheelEnabled: false
                showScrollBar: false
                fadeEdges: false
                rowFadeEnabled: false
                spacing: Theme.spacingXS

                model: ScriptModel {
                    values: root.items
                    objectProp: "key"
                }

                add: Transition {
                    enabled: root.animate
                    NumberAnimation {
                        property: "opacity"
                        from: 0
                        to: 1
                        duration: root.fadeDuration
                    }
                }

                remove: Transition {
                    enabled: root.animate
                    NumberAnimation {
                        property: "opacity"
                        to: 0
                        duration: root.fadeDuration
                    }
                }

                // Opacity is restored here too, or a row displaced mid fade-in stays translucent.
                addDisplaced: Transition {
                    enabled: root.animate
                    LevelEase {
                        property: "y"
                        duration: root.collapseDuration
                    }
                    NumberAnimation {
                        property: "opacity"
                        to: 1
                        duration: root.fadeDuration
                    }
                }

                removeDisplaced: Transition {
                    enabled: root.animate
                    SequentialAnimation {
                        PauseAnimation {
                            duration: root.fadeDuration
                        }
                        LevelEase {
                            property: "y"
                            duration: root.collapseDuration
                        }
                    }
                    NumberAnimation {
                        property: "opacity"
                        to: 1
                        duration: root.fadeDuration
                    }
                }

                delegate: Rectangle {
                    id: bar

                    required property var modelData
                    readonly property color accent: root.accent(bar.modelData)
                    readonly property color track: Theme.surfaceContainerHighest
                    readonly property color fill: Contrast.mix(bar.track, bar.accent, root.metrics.barFillMix)
                    readonly property color ink: Contrast.readableOnAll([bar.fill, bar.track], [Theme.surfaceText, Theme.surface])
                    readonly property real inset: (bar.height - root.metrics.icon) / 2
                    property real shown: root.level(bar.modelData)

                    width: barList.width
                    height: root.metrics.row
                    radius: bar.height / 2
                    color: bar.track
                    Accessible.role: Accessible.StaticText
                    Accessible.name: root.accessibleName(bar.modelData)

                    Behavior on shown {
                        enabled: !Theme.reduceMotion
                        LevelEase {}
                    }

                    // Never narrower than a circle, so a low device still shows its level behind the icon.
                    Rectangle {
                        anchors.left: parent.left
                        anchors.top: parent.top
                        anchors.bottom: parent.bottom
                        visible: bar.shown > 0
                        width: Math.max(bar.height, bar.width * bar.shown / 100)
                        radius: bar.radius
                        color: bar.fill
                    }

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: bar.inset
                        anchors.rightMargin: bar.inset
                        spacing: root.metrics.innerGap

                        DeviceGlyph {
                            device: bar.modelData
                            accent: bar.ink
                            badges: false
                            size: root.metrics.icon
                        }

                        StudioLabel {
                            Layout.fillWidth: true
                            text: bar.modelData.name
                            font.pixelSize: root.metrics.labelFont
                            font.weight: Theme.fontWeightMedium
                            color: bar.ink
                        }

                        StyledText {
                            text: root.percentText(bar.modelData)
                            font.pixelSize: root.metrics.labelFont
                            font.weight: Theme.fontWeightMedium
                            font.features: {
                                "tnum": 1
                            }
                            color: bar.ink
                        }

                        Rectangle {
                            visible: bar.modelData.charging
                            Layout.preferredWidth: root.metrics.boltCircle
                            Layout.preferredHeight: root.metrics.boltCircle
                            radius: width / 2
                            color: bar.accent

                            DIcon {
                                anchors.centerIn: parent
                                name: "bolt"
                                size: Theme.iconSizeSmall
                                filled: true
                                color: Contrast.readableOn(bar.accent, [Theme.surface, Theme.surfaceText])
                            }
                        }
                    }
                }
            }
        }
    }
}
