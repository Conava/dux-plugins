pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import qs.Common
import qs.DCommon.Common as DCommon
import qs.DCommon.Widgets

Item {
    id: root

    property StudioMetrics metrics: null
    property string layout: "compact"
    property var model: []
    property bool active: false
    property real topRadius: Theme.groupedListOuterRadius
    property real bottomRadius: Theme.groupedListOuterRadius
    property bool spread: false

    readonly property int count: model.length
    readonly property int columns: Math.max(1, count)

    LayoutMirroring.enabled: I18n.isRtl
    LayoutMirroring.childrenInherit: true

    visible: count > 0
    implicitHeight: count === 0 ? 0 : body.implicitHeight

    Loader {
        id: body
        width: parent.width
        active: root.count > 0
        sourceComponent: root.layout === "compact" ? summaryComp : root.layout === "grid" ? gridComp : root.layout === "chips" ? chipsComp : listComp
    }

    Component {
        id: summaryComp

        FrameCard {
            id: summary

            readonly property real innerWidth: width - pad * 2
            readonly property real naturalWidth: measureRow.implicitWidth
            readonly property bool wrapped: root.count > 2 && naturalWidth > innerWidth
            readonly property int columns: wrapped ? 2 : root.columns
            readonly property bool cells: root.spread || wrapped

            height: summaryGrid.implicitHeight + pad * 2

            Row {
                id: measureRow
                visible: false
                spacing: root.metrics.statsGap

                Repeater {
                    model: root.model

                    SummaryEntry {
                        required property var modelData

                        label: modelData.label
                        value: modelData.value
                        reserve: modelData.reserve ?? ""
                        iconName: modelData.icon
                        ratio: modelData.ratio ?? -1
                    }
                }
            }

            Column {
                id: summaryGrid
                anchors.horizontalCenter: parent.horizontalCenter
                spacing: root.metrics.innerGap

                Repeater {
                    model: Math.ceil(root.count / summary.columns)

                    Row {
                        required property int index

                        anchors.horizontalCenter: parent.horizontalCenter
                        spacing: summary.cells ? 0 : root.metrics.statsGap

                        Repeater {
                            model: root.model.slice(parent.index * summary.columns, (parent.index + 1) * summary.columns)

                            SummaryEntry {
                                required property var modelData

                                width: summary.cells ? Math.floor(summary.innerWidth / summary.columns) : implicitWidth
                                label: modelData.label
                                value: modelData.value
                                iconName: modelData.icon
                                ratio: modelData.ratio ?? -1
                                bad: modelData.bad === true
                            }
                        }
                    }
                }
            }
        }
    }

    Component {
        id: gridComp

        Flow {
            spacing: Theme.groupedListGap

            Repeater {
                model: root.model

                StudioTile {
                    id: tile

                    required property var modelData
                    required index

                    metrics: root.metrics
                    count: root.count
                    topRadius: Theme.cornerRadiusM
                    bottomRadius: Theme.cornerRadiusM
                    color: Theme.chipSurface
                    label: tile.modelData.label
                    value: tile.modelData.value
                    valueColor: root.tone(tile.modelData.bad, Theme.surfaceText)

                    leading: DIcon {
                        name: tile.modelData.icon
                        size: root.metrics.iconLarge
                        color: root.tone(tile.modelData.bad, Theme.primary)
                    }
                }
            }
        }
    }

    Component {
        id: chipsComp

        FrameCard {
            height: chipFlow.implicitHeight + pad * 2

            StudioChipFlow {
                id: chipFlow
                width: parent.width
                model: root.model

                delegate: StudioChip {
                    id: chip

                    metrics: root.metrics

                    maximumWidth: chipFlow.chipMaxWidth

                    required property var modelData

                    value: chip.modelData.value
                    valueColor: root.tone(chip.modelData.bad, Theme.surfaceText)
                    Accessible.name: chip.modelData.label + ": " + chip.modelData.value

                    leading: DIcon {
                        name: chip.modelData.icon
                        size: root.metrics.compactGlyph
                        color: root.tone(chip.modelData.bad, Theme.primary)
                    }
                }
            }
        }
    }

    Component {
        id: listComp

        Column {
            id: listColumn
            spacing: Theme.groupedListGap

            Repeater {
                model: root.model

                StatRow {
                    required property var modelData
                    required property int index

                    width: listColumn.width
                    label: modelData.label
                    value: modelData.value
                    iconName: modelData.icon
                    ratio: modelData.ratio ?? -1
                    bad: modelData.bad === true
                    radii: root.metrics.cornerRadii(index, root.count, 1, root.topRadius, root.bottomRadius)
                }
            }
        }
    }

    component FrameCard: StudioCard {
        metrics: root.metrics
        restRadius: Theme.groupedListInnerRadius
        topLeftRadius: root.topRadius
        topRightRadius: root.topRadius
        bottomLeftRadius: root.bottomRadius
        bottomRightRadius: root.bottomRadius
    }

    function tone(bad, normal) {
        return bad === true ? Theme.error : normal;
    }

    component StatGlyph: DRingGauge {
        id: glyph
        property string iconName: ""
        property real ratio: -1
        property bool bad: false

        implicitWidth: root.metrics.icon
        implicitHeight: implicitWidth
        value: ratio
        strokeWidth: Theme.outlineWidthFocused
        trackGap: Theme.spacingXXS
        ringColor: root.tone(bad, Theme.primary)
        animated: root.active

        DIcon {
            anchors.centerIn: parent
            name: glyph.iconName
            size: glyph.ratio >= 0 ? root.metrics.iconInRing : root.metrics.icon
            color: root.tone(glyph.bad, Theme.primary)
        }
    }

    component SummaryEntry: Item {
        id: entry
        property string label: ""
        property string value: ""
        // Widest value this stat can show, so a wrap decision does not flip when the value changes
        property string reserve: ""
        property string iconName: ""
        property real ratio: -1
        property bool bad: false

        readonly property real reserveWidth: reserve === "" ? 0 : DCommon.Fonts.textWidth(valueText.font, reserve.replace(/\d/g, DCommon.Fonts.widestDigit(valueText.font)))

        implicitWidth: entryGlyph.width + entryRow.spacing + Math.max(labelText.implicitWidth, valueText.implicitWidth, entry.reserveWidth)
        implicitHeight: entryRow.implicitHeight
        Accessible.role: Accessible.StaticText
        Accessible.name: label + ": " + value

        Row {
            id: entryRow
            anchors.horizontalCenter: parent.horizontalCenter
            spacing: root.metrics.innerGap

            StatGlyph {
                id: entryGlyph
                anchors.verticalCenter: parent.verticalCenter
                implicitWidth: root.metrics.iconLarge
                iconName: entry.iconName
                ratio: entry.ratio
                bad: entry.bad
            }

            Column {
                readonly property real room: entry.width - entryGlyph.width - entryRow.spacing
                anchors.verticalCenter: parent.verticalCenter
                width: Math.min(implicitWidth, room)

                StudioLabel {
                    id: labelText
                    width: Math.min(implicitWidth, parent.room)
                    text: entry.label
                    font.pixelSize: root.metrics.fontSmall
                    color: Theme.onSurfaceVariant
                }

                StudioLabel {
                    id: valueText
                    width: Math.min(implicitWidth, parent.room)
                    text: entry.value
                    font.pixelSize: root.metrics.fontMedium
                    font.weight: Theme.fontWeightMedium
                    font.features: {
                        "tnum": 1
                    }
                    color: root.tone(entry.bad, Theme.onSurface)
                }
            }
        }
    }

    component StatRow: StudioCard {
        id: row
        metrics: root.metrics
        property string label: ""
        property string value: ""
        property string iconName: ""
        property real ratio: -1
        property bool bad: false
        property var radii

        pad: 0
        height: Math.max(root.metrics.row, rowContent.implicitHeight + Theme.spacingXS * 2)
        restRadius: Theme.groupedListInnerRadius
        topLeftRadius: radii?.topLeft ?? restRadius
        topRightRadius: radii?.topRight ?? restRadius
        bottomLeftRadius: radii?.bottomLeft ?? restRadius
        bottomRightRadius: radii?.bottomRight ?? restRadius
        Accessible.role: Accessible.StaticText
        Accessible.name: label + ": " + value

        RowLayout {
            id: rowContent
            anchors.fill: parent
            anchors.topMargin: Theme.spacingXS
            anchors.bottomMargin: Theme.spacingXS
            spacing: root.metrics.innerGap

            StatGlyph {
                iconName: row.iconName
                ratio: row.ratio
                bad: row.bad
            }

            StudioLabel {
                Layout.fillWidth: true
                text: row.label
                font.pixelSize: root.metrics.fontMedium
                font.weight: Theme.fontWeightMedium
                color: Theme.onSurface
            }

            StyledText {
                text: row.value
                font.pixelSize: root.metrics.fontMedium
                font.weight: Theme.fontWeightMedium
                font.features: {
                    "tnum": 1
                }
                color: root.tone(row.bad, Theme.onSurface)
                wrapMode: Text.NoWrap
            }
        }
    }
}
