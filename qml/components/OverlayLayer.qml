import QtQuick
import VGRPresenterUI

// The on-air overlay layer: one DesignPreview per active overlay. `underSlide` picks the
// placement group, which is also the draw order (under -> slide -> over), so a tile and a
// full output window cannot disagree about it.
Repeater {
    // NOT `layer`: inside a delegate that is an Item, `layer` is the Item's own grouped property
    // (layer.enabled / layer.effect), so `layer.underSlide` read nothing, every overlay counted as
    // "not under the slide" and the under / over groups were never told apart.
    id: overlayGroup

    property bool underSlide: false
    property bool blacked: false

    model: blacked ? [] : LiveOutputService.activeOverlays
    delegate: DesignPreview {
        required property var modelData
        readonly property var design: OverlayLibraryService.design(modelData.id)
        readonly property bool placedUnder: design.placeUnderSlide === true
        objectName: "selfTestOverlayLayer_" + modelData.id + (overlayGroup.underSlide ? "_under" : "_over")
        anchors.fill: parent
        visible: overlayGroup.underSlide ? placedUnder : !placedUnder
        showCheckerboard: false
        blocks: design.blocks ?? []
        background: design.background ?? "transparent"
    }
}
