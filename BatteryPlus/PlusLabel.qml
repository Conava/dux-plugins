import QtQuick
import qs.DCommon.Widgets

// One line of text that elides and shows the full text in a tooltip when it does.
StyledText {
    id: root

    wrapMode: Text.NoWrap
    elide: Text.ElideRight

    MouseArea {
        id: hover
        anchors.fill: parent
        enabled: root.truncated
        hoverEnabled: true
        acceptedButtons: Qt.NoButton
    }

    DTooltipHost {
        target: root
        hoverArea: hover
        text: root.truncated ? root.text : null
    }
}
