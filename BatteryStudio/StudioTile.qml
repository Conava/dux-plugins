import QtQuick
import qs.Common
import qs.DCommon.Widgets

DCard {
    id: tile

    property StudioMetrics metrics: null
    property string label: ""
    property string value: ""
    property color valueColor: Theme.surfaceText
    property int index: 0
    property int count: 1
    property real topRadius: Theme.groupedListOuterRadius
    property real bottomRadius: Theme.groupedListOuterRadius
    property alias leading: leadingBox.data

    property int columns: Math.max(1, Math.min(count, tile.metrics.tileColumns))
    readonly property int span: index === count - 1 ? columns - index % columns : 1
    readonly property real cellWidth: Math.floor(((parent?.width ?? 0) - Theme.groupedListGap * (columns - 1)) / columns)
    readonly property var radii: tile.metrics.cornerRadii(index, count, columns, topRadius, bottomRadius)

    width: cellWidth * span + Theme.groupedListGap * (span - 1)
    height: tileRow.implicitHeight + tile.metrics.tile * 2
    pad: 0
    restRadius: Theme.groupedListInnerRadius
    topLeftRadius: radii.topLeft
    topRightRadius: radii.topRight
    bottomLeftRadius: radii.bottomLeft
    bottomRightRadius: radii.bottomRight
    Accessible.role: Accessible.StaticText
    Accessible.name: label + ": " + value

    Row {
        id: tileRow
        x: tile.metrics.innerGap
        y: tile.metrics.tile
        width: parent.width - tile.metrics.innerGap * 2
        spacing: tile.metrics.innerGap

        Item {
            id: leadingBox
            anchors.verticalCenter: parent.verticalCenter
            width: childrenRect.width
            height: childrenRect.height
        }

        Column {
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width - leadingBox.width - parent.spacing

            StyledText {
                width: parent.width
                text: tile.value
                font.pixelSize: tile.metrics.fontMedium
                font.weight: Theme.fontWeightBold
                font.features: {
                    "tnum": 1
                }
                color: tile.valueColor
                wrapMode: Text.NoWrap
                elide: Text.ElideRight
            }

            StyledText {
                width: parent.width
                text: tile.label
                font.pixelSize: tile.metrics.fontSmall
                color: Theme.onSurfaceVariant
                wrapMode: Text.NoWrap
                elide: Text.ElideRight
            }
        }
    }
}
