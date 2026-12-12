import qs.Common
import qs.DCommon.Widgets

DDetailChip {
    property StudioMetrics metrics: null

    implicitHeight: metrics?.chip ?? 0
    radius: Theme.fullRadius(width, height)
}
