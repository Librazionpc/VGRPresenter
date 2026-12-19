import QtQuick
import QtQuick.Controls
import VGRPresenterUI

// Running probes: style template changes, max words and NDI re-enable. THE ONE Main.qml CREATES.
// Self-test code (VGR_SELFTEST=1 only), moved out of Main.qml. The files are one object, each extending the one before
// it (after SelfTestProbesOutputs, the last): properties and functions are shared through `selftest`,
// an id is file-local unless it is aliased below, and `window` / Main.qml's ids are reachable as before.
SelfTestProbesOutputs {
    id: selftest

    // ids other files use
    property alias selfTestMetaRead: selfTestMetaRead

    Timer {
        id: selfTestMetaRead
        interval: 1000
        onTriggered: {
            const key = selftest.metaNewKey(selftest.metaClickKey ? [selftest.metaClickKey] : [])
            const f = selftest.metaFacts(key)
            selftest.metaDragKey = key
            let dist = -1
            if (f) {
                const cx = f.x + f.w / 2
                const cy = f.y + f.h / 2
                dist = Math.round(Math.sqrt(Math.pow(cx - selftest.metaDropAt.x, 2)
                                            + Math.pow(cy - selftest.metaDropAt.y, 2)))
            }
            console.log("[SELFTEST-METAPAL] drag token=" + selftest.metaDragToken
                        + " newKey=" + JSON.stringify(key)
                        + " delegate=" + (f ? "yes" : "no")
                        + " text=" + JSON.stringify(f ? f.text : "")
                        + " center=" + (f ? Math.round(f.x + f.w / 2) + "," + Math.round(f.y + f.h / 2) : "?")
                        + " dropAt=" + selftest.metaDropAt.x + "," + selftest.metaDropAt.y
                        + " distance=" + dist
                        + " textOk=" + (!!f && f.text === selftest.metaDragToken)
                        + " landed=" + (dist >= 0 && dist <= 60)
                        + " box=" + (f ? Math.round(f.w) + "x" + Math.round(f.h) : "?")
                        + " font=" + (f ? String(f.font) : "?")
                        + " autoSize=" + JSON.stringify(f ? f.autoSize : "")
                        + " bind=" + JSON.stringify(f ? f.bind : "")
                        + " wantBind=" + JSON.stringify(String(selftest.metaAll[selftest.metaAll.length - 1].bind === undefined ? "" : selftest.metaAll[selftest.metaAll.length - 1].bind))
                        + " bindOk=" + (!!f && f.bind === String(selftest.metaAll[selftest.metaAll.length - 1].bind === undefined ? "" : selftest.metaAll[selftest.metaAll.length - 1].bind)))
            const canvas = SelfTest.findItem("selfTestCanvas")
            const palette = SelfTest.findItem("selfTestMetadataPalette")
            const obj = editScreen.canvasObjectByKey(selftest.metaClickKey)
            if (canvas && palette && obj) {
                const p = palette.mapToItem(canvas, 0, 0)
                obj.x = Math.round(p.x + 24)
                obj.y = Math.round(p.y + palette.height - 46)
                selftest.metaUnderAt = palette.mapToItem(null, 24, palette.height - 34)
                selftest.metaPadAt = { x: Math.round(selftest.metaUnderAt.x),
                                     y: Math.round(selftest.metaUnderAt.y) }
            } else {
                console.log("[SELFTEST-METAPAL] popup canvas=" + (canvas ? "yes" : "no")
                            + " palette=" + (palette ? "yes" : "no")
                            + " item=" + (obj ? "yes" : "no"))
            }
            selfTestMetaPopup.restart()
        }
    }

    Timer {
        id: selfTestMetaPopup
        interval: 900               // the moved item's own delegate, re-laid out
        onTriggered: {
            const pal = SelfTest.findItem("selfTestMetadataPalette")
            const del = SelfTest.findItem("canvasItem_" + selftest.metaClickKey)
            // 1. On a CHIP: the field's own pointing hand must win (the canvas'
            //    I-beam used to shadow it app-wide — the report's own symptom).
            const chip = SelfTest.itemCenter(selftest.metaChipName(selftest.metaDragToken))
            selftest.metaChipCursor = SelfTest.cursorAt(chip.x, chip.y)
            // 2. On the panel's PADDING, over the text item beneath it: the
            //    panel's arrow — never the I-beam the item below claims.
            selftest.metaPanelCursor = SelfTest.cursorAt(selftest.metaPadAt.x, selftest.metaPadAt.y)
            // 3. The mechanism behind both, measured directly: while the panel
            //    is open over it, the item below reads BLOCKED (its cursor
            //    claims are dropped and its hover areas go quiet).
            selftest.metaBlocked = del ? AppCursor.blocked(del) : false
            const chipOk = selftest.metaChipCursor === "HAND"
            const padOk = selftest.metaPanelCursor !== "IBEAM"
            selftest.metaPopupOk = chipOk && padOk && selftest.metaBlocked
            selfTestMetaOutside.restart()
        }
    }

    Timer {
        id: selfTestMetaOutside
        interval: 700               // the moved item's delegate, re-laid out clear of the panel
        onTriggered: {
            const canvas = SelfTest.findItem("selfTestCanvas")
            const palette = SelfTest.findItem("selfTestMetadataPalette")
            const obj = editScreen.canvasObjectByKey(selftest.metaClickKey)
            if (canvas && palette && obj) {
                // The canvas is SCALED (stage units), the card is not. Compare in
                // scene space — the space the click itself uses — or a spot the
                // test calls "outside" lands inside a card wider than its stage
                // width. And "outside" must clear the card by a margin: a spot
                // that touches its edge tests the edge, not the dismiss.
                const pc = palette.mapToItem(null, 0, 0)
                const spots = [ { x: canvas.width * 0.10, y: canvas.height * 0.90 },
                                { x: canvas.width * 0.74, y: canvas.height * 0.90 },
                                { x: canvas.width * 0.10, y: canvas.height * 0.04 },
                                { x: canvas.width * 0.74, y: canvas.height * 0.04 } ]
                const margin = 24
                let pick = spots[0]
                for (let i = 0; i < spots.length; ++i) {
                    const at = canvas.mapToItem(null, spots[i].x + obj.width / 2,
                                                      spots[i].y + obj.height / 2)
                    const inPanel = at.x >= pc.x - margin && at.x <= pc.x + palette.width + margin
                                    && at.y >= pc.y - margin && at.y <= pc.y + palette.height + margin
                    if (!inPanel) { pick = spots[i]; break }
                }
                obj.x = Math.round(pick.x)
                obj.y = Math.round(pick.y)
                selftest.metaOutsideAt = { x: Math.round(obj.x + obj.width / 2),
                                         y: Math.round(obj.y + obj.height / 2) }
            }
            selfTestMetaDismiss.restart()
        }
    }

    Timer {
        id: selfTestMetaDismiss
        interval: 700               // the item's delegate at its new home
        onTriggered: {
            // 4. And a click OUTSIDE the box closes it. The card covers most of
            //    the (scaled) canvas now, so "outside" is read from the card's
            //    own scene rect: a point just left of its edge. A click is an OS
            //    event, so the verdict is read a beat later — inside this JS call
            //    it raced the event and reported a box the click had not reached.
            const pal = SelfTest.findItem("selfTestMetadataPalette")
            const at = pal ? pal.mapToItem(null, 0, 0) : { x: 0, y: 0 }
            const clickX = Math.max(8, Math.round(at.x - 40))
            const clickY = Math.round(at.y + (pal ? pal.height : 0) / 2)
            SelfTest.click(clickX, clickY)
            selftest.metaClickAt = { x: clickX, y: clickY }
            selfTestMetaDismissRead.restart()
        }
    }

    Timer {
        id: selfTestMetaDismissRead
        interval: 600
        onTriggered: {
            const palette = SelfTest.findItem("selfTestMetadataPalette")
            const at = palette ? palette.mapToItem(null, 0, 0) : null
            selftest.metaClosedAfterOutside = !editScreen.metadataPaletteOpen
            selftest.metaDismissOk = selftest.metaClosedAfterOutside
            console.log("[SELFTEST-METAPAL] popup chipCursor=" + selftest.metaChipCursor
                        + " padCursor=" + selftest.metaPanelCursor
                        + " blocked=" + selftest.metaBlocked
                        + " outsideAt=" + selftest.metaOutsideAt.x + "," + selftest.metaOutsideAt.y
                        + " panelAt=" + (at ? Math.round(at.x) + "," + Math.round(at.y)
                                             + " " + Math.round(palette.width) + "x" + Math.round(palette.height)
                                           : "?")
                        + " clickAt=" + (selftest.metaClickAt ? Math.round(selftest.metaClickAt.x) + ","
                                                           + Math.round(selftest.metaClickAt.y) : "?")
                        + " closedAfterOutsideClick=" + selftest.metaClosedAfterOutside
                        + " panelOpen=" + editScreen.metadataPaletteOpen
                        + " cursorOk=" + selftest.metaPopupOk
                        + " dismissOk=" + selftest.metaDismissOk)
            console.log("[SELFTEST-METAPAL] summary clickAdded=" + (selftest.metaClickKey !== "")
                        + " dragAdded=" + (selftest.metaDragKey !== "")
                        + " cursorOk=" + selftest.metaPopupOk
                        + " dismissOk=" + selftest.metaDismissOk)
            SelfTest.activate()
            SelfTest.grab("selfTestMetadataPalette", "meta_palette.png")
            selfTestMetaDone.restart()
        }
    }

    Timer {
        id: selfTestMetaDone
        interval: 2500              // the grab saves asynchronously
        onTriggered: SelfTest.quit()
    }

    Timer {
        id: selfTestItemColorStart
        running: typeof SelfTestItemColor !== "undefined" && SelfTestItemColor
        interval: 9000              // boot, then a show to put on the canvas
        onTriggered: {
            SelfTest.activate()
            window.currentView = "edit"
            editScreen.newShow()
            selftest.itemColorStep = 0
            selfTestItemColorTick.restart()
        }
    }

    Timer {
        id: selfTestItemColorTick
        interval: 700
        repeat: true
        onTriggered: {
            const step = selftest.itemColorStep++
            if (step === 0) {
                // RECTANGLE — the delegate's own fill box.
                const shape = editScreen.addCanvasItem("shape")
                if (!shape) {
                    console.log("[SELFTEST-ITEMCOLOR] no shape item — the scenario cannot run")
                    SelfTest.quit()
                    return
                }
                shape.meta = Object.assign({}, shape.meta, { shapeType: "rectangle" })
                shape.style.backgroundColor = Theme.controlBg
                selftest.itemColorRectKey = shape.key
                selftest.itemColorRectBefore = selftest.itemColorItemHex(shape.key)
                SelfTest.grab("canvasItem_" + shape.key, "itemcolor_rect_before.png")
                selftest.itemColorOpenFor(shape.key, "itemBackground")
            } else if (step === 1) {
                selftest.itemColorApply(100)
            } else if (step === 2) {
                const r = selftest.itemColorRead(selftest.itemColorRectKey)
                selftest.itemColorRectSolidItem = r.item
                selftest.itemColorRectSolidDelegate = r.delegate
                console.log("[SELFTEST-ITEMCOLOR] rect solid key=" + selftest.itemColorRectKey
                            + " before=" + selftest.itemColorRectBefore
                            + " item=" + selftest.itemColorRectSolidItem
                            + " itemA=" + selftest.itemColorAlpha(selftest.itemColorRectSolidItem).toFixed(3)
                            + " delegate=" + selftest.itemColorRectSolidDelegate
                            + " delegateA=" + selftest.itemColorAlpha(selftest.itemColorRectSolidDelegate).toFixed(3))
                SelfTest.grab("canvasItem_" + selftest.itemColorRectKey, "itemcolor_rect_solid.png")
                selftest.itemColorOpenFor(selftest.itemColorRectKey, "itemBackground")
            } else if (step === 3) {
                selftest.itemColorApply(30)
            } else if (step === 4) {
                const r = selftest.itemColorRead(selftest.itemColorRectKey)
                selftest.itemColorRectFadedItem = r.item
                selftest.itemColorRectFadedDelegate = r.delegate
                console.log("[SELFTEST-ITEMCOLOR] rect faded item=" + selftest.itemColorRectFadedItem
                            + " itemA=" + selftest.itemColorAlpha(selftest.itemColorRectFadedItem).toFixed(3)
                            + " delegate=" + selftest.itemColorRectFadedDelegate
                            + " delegateA=" + selftest.itemColorAlpha(selftest.itemColorRectFadedDelegate).toFixed(3))
                // CIRCLE — the drawsOwnBody branch (shapeContent paints it).
                const circle = editScreen.addCanvasItem("shape")
                if (circle) {
                    circle.meta = Object.assign({}, circle.meta, { shapeType: "circle" })
                    circle.style.backgroundColor = Theme.controlBg
                    selftest.itemColorCircleKey = circle.key
                    selftest.itemColorCircleBefore = selftest.itemColorItemHex(circle.key)
                    SelfTest.grab("canvasItem_" + circle.key, "itemcolor_circle_before.png")
                    selftest.itemColorOpenFor(circle.key, "itemBackground")
                } else {
                    console.log("[SELFTEST-ITEMCOLOR] no circle item — the body branch is unmeasured")
                    selftest.itemColorCircleKey = ""
                }
            } else if (step === 5) {
                if (selftest.itemColorCircleKey !== "")
                    selftest.itemColorApply(100)
            } else if (step === 6) {
                const r = selftest.itemColorRead(selftest.itemColorCircleKey)
                selftest.itemColorCircleSolidItem = r.item
                selftest.itemColorCircleSolidDelegate = r.delegate
                console.log("[SELFTEST-ITEMCOLOR] circle solid key=" + selftest.itemColorCircleKey
                            + " before=" + selftest.itemColorCircleBefore
                            + " item=" + selftest.itemColorCircleSolidItem
                            + " itemA=" + selftest.itemColorAlpha(selftest.itemColorCircleSolidItem).toFixed(3)
                            + " delegate=" + selftest.itemColorCircleSolidDelegate
                            + " delegateA=" + selftest.itemColorAlpha(selftest.itemColorCircleSolidDelegate).toFixed(3))
                if (selftest.itemColorCircleKey !== "") {
                    SelfTest.grab("canvasItem_" + selftest.itemColorCircleKey, "itemcolor_circle_solid.png")
                    selftest.itemColorOpenFor(selftest.itemColorCircleKey, "itemBackground")
                }
            } else if (step === 7) {
                if (selftest.itemColorCircleKey !== "")
                    selftest.itemColorApply(30)
            } else if (step === 8) {
                const r = selftest.itemColorRead(selftest.itemColorCircleKey)
                selftest.itemColorCircleFadedItem = r.item
                selftest.itemColorCircleFadedDelegate = r.delegate
                console.log("[SELFTEST-ITEMCOLOR] circle faded item=" + selftest.itemColorCircleFadedItem
                            + " itemA=" + selftest.itemColorAlpha(selftest.itemColorCircleFadedItem).toFixed(3)
                            + " delegate=" + selftest.itemColorCircleFadedDelegate
                            + " delegateA=" + selftest.itemColorAlpha(selftest.itemColorCircleFadedDelegate).toFixed(3))
                // THE KNOWN-GOOD PATH, in the same run: a text item's own colour.
                const text = editScreen.addCanvasItem("text")
                if (text) {
                    selftest.itemColorTextKey = text.key
                    selftest.itemColorTextBefore = selftest.itemColorHex(text.meta ? text.meta.color : "")
                    selftest.itemColorOpenWith(text.key, "textColor")
                } else {
                    selftest.itemColorTextKey = ""
                    selftest.itemColorTextBefore = "(no text item)"
                }
            } else if (step === 9) {
                selftest.itemColorApply(100)
            } else if (step === 10) {
                // Read back by KEY, like every other item in this scenario.
                const text = selftest.itemColorTextKey !== ""
                    ? selftest.itemColorItemOf(selftest.itemColorTextKey) : null
                selftest.itemColorTextAfter = text && text.meta
                    ? selftest.itemColorHex(text.meta.color) : ""
                console.log("[SELFTEST-ITEMCOLOR] text before=" + selftest.itemColorTextBefore
                            + " after=" + selftest.itemColorTextAfter
                            + " a=" + selftest.itemColorAlpha(selftest.itemColorTextAfter).toFixed(3))
            } else if (step === 11) {
                selftest.itemColorClickProbe("circle-under-text", "canvasItem_" + selftest.itemColorCircleKey)
            } else if (step === 12) {
                selftest.itemColorClickProbe("text", "canvasItem_" + selftest.itemColorTextKey)
            } else if (step === 13) {
                selftest.itemColorCycleFirst = selftest.itemColorCycleClick("click1", selftest.itemColorTextKey)
            } else if (step === 14) {
                selftest.itemColorCycleSecond = selftest.itemColorCycleClick("click2", selftest.itemColorTextKey)
            } else if (step === 15) {
                console.log("[SELFTEST-ITEMCOLOR] cycle summary first=" + selftest.itemColorCycleFirst
                            + " second=" + selftest.itemColorCycleSecond)
                selfTestItemColorTick.stop()
                selfTestItemColorDone.start()
            }
        }
    }

    Timer {
        id: selfTestItemColorDone
        interval: 1500              // the grabs save asynchronously
        onTriggered: {
            // The property half of the verdict; the runner adds the pixel half.
            const ok = (v) => selftest.itemColorAlpha(v) >= 0.9
            const faded = (v) => selftest.itemColorAlpha(v) > 0 && selftest.itemColorAlpha(v) < 0.4
            const rectOk = ok(selftest.itemColorRectSolidItem) && ok(selftest.itemColorRectSolidDelegate)
                && faded(selftest.itemColorRectFadedItem) && faded(selftest.itemColorRectFadedDelegate)
            const circleOk = selftest.itemColorCircleKey !== ""
                && ok(selftest.itemColorCircleSolidItem) && ok(selftest.itemColorCircleSolidDelegate)
                && faded(selftest.itemColorCircleFadedItem) && faded(selftest.itemColorCircleFadedDelegate)
            // The click-through: the second tap at the shared point must land
            // on the SHAPE, not on the text item that answered the first one.
            const cycleOk = selftest.itemColorCycleSecond === selftest.itemColorCircleKey
            console.log("[SELFTEST-ITEMCOLOR] summary rectPropsOk=" + rectOk
                        + " circlePropsOk=" + circleOk
                        + " cycleOk=" + cycleOk)
            console.log("[SELFTEST-ITEMCOLOR] verdict=" + (rectOk && circleOk && cycleOk
                        ? "PROPS-OK" : "NOT-APPLIED"))
            SelfTest.quit()
        }
    }

    Timer {
        id: selfTestTableFolderStart
        running: typeof SelfTestTableFolder !== "undefined" && SelfTestTableFolder
        // Boot, the library's own load and the first frame: the sweep writes
        // into the library the boot is still filling, so it must not race it.
        interval: 9000
        onTriggered: {
            const dir = (typeof SelfTestTableFolderDir !== "undefined" && SelfTestTableFolderDir) || ""
            console.log("[SELFTEST-TABLEFOLDER] start dir=" + dir)
            const started = dir !== "" && TheTableService.importSermonFolder(dir)
            console.log("[SELFTEST-TABLEFOLDER] started=" + started)
            if (!started) {
                console.log("[SELFTEST-TABLEFOLDER] result started=false notices=0")
                selfTestTableFolderQuit.restart()
                return
            }
            selfTestTableFolderTick.restart()
        }
    }

    Timer {
        id: selfTestTableFolderTick
        interval: 500
        repeat: true
        onTriggered: {
            ++selftest.tableFolderTick
            selftest.tableFolderCollect()
            const settled = !TheTableService.importing && selftest.tableFolderTick > 4
            const bounded = selftest.tableFolderTick >= 120
            if (!settled && !bounded)
                return
            selfTestTableFolderTick.stop()
            selftest.tableFolderCollect()
            let refused = ""
            for (let i = 0; i < selftest.tableFolderSeen.length; ++i)
                if (String(selftest.tableFolderSeen[i]).indexOf("Skipped ") === 0)
                    refused = selftest.tableFolderSeen[i]
            // The overlay shows ONE card at a time and queues the rest (NotificationCenter.current is the
            // front): "Importing…" is in front and the refusal waits behind it. So the notices raised are
            // counted in the queue, and the cards ahead of the refusal are let go — as their timeouts would
            // — until the refusal is the card on screen; its wording is then read off that card.
            const cards = NotificationCenter.items.length
            for (let i = 0; i < 6 && NotificationCenter.current
                            && String(NotificationCenter.current.message).indexOf("Skipped ") !== 0; ++i)
                NotificationCenter.dismiss(NotificationCenter.current.id)
            const last = SelfTest.findItem("selfTestToastCard")
            console.log("[SELFTEST-TABLEFOLDER] summary importing=" + TheTableService.importing
                        + " tick=" + selftest.tableFolderTick
                        + " notices=" + selftest.tableFolderSeen.length
                        + " refusedLen=" + refused.length
                        + " bounded=" + bounded)
            console.log("[SELFTEST-TABLEFOLDER] cards=" + cards
                        + " lastMessage=" + (last ? last.message : ""))
            selfTestTableFolderQuit.restart()
        }
    }

    Timer {
        id: selfTestTableFolderQuit
        interval: 1500              // the log lines above, on their way to the log
        onTriggered: SelfTest.quit()
    }

    // ---- A STYLE'S SHOWS TEMPLATE CHANGED REACHES THE NEXT SHOW SLIDE (VGR_SELFTEST=1 VGR_STYLESHOWS_TEST=1).
    // Opens a normal show, takes slide 0, logs the template the Show page uses and the text box the monitor tile
    // composes; switches the active style's Shows template (the Styles page's own call), takes slide 0 again and
    // logs both again; then puts the style's template back.
    Timer {
        id: selfTestStyleShows
        running: typeof SelfTestStyleShows !== "undefined" && String(SelfTestStyleShows) !== ""
        interval: 1500
        repeat: true
        property int phase: 0
        property int tries: 0
        property int styleRow: -1
        property string original: ""
        property string styleId: ""
        property var savedDesign: null
        property var savedCategories: null
        property string showCat: ""
        function report(tag) {
            const center = SelfTest.findItem("selfTestShowCenter")
            const raw = LiveOutputService.stagedSlideRaw || ({})
            const tile = LiveOutputService.previewWithStyle(raw, selfTestStyleShows.styleId)
            const box = (tile.blocks || []).find((b) => String(b.kind) === "text")
            const pageView = center ? LiveOutputService.previewWithActiveStyle(center.renderSlide((center.slides || [])[0])) : ({})
            const pageBox = (pageView.blocks || []).find((b) => String(b.kind) === "text")
            const geom = (b) => b ? (Number(b.x).toFixed(0) + "," + Number(b.y).toFixed(0) + " " + Number(b.width).toFixed(0)
                                     + "x" + Number(b.height).toFixed(0)) : "none"
            console.log("[SELFTEST-STYLESHOWS] " + tag + " styleShows=" + StyleListModel.getStyle(selfTestStyleShows.styleRow).familyTemplateShows
                        + " showPageTemplate=" + (center ? center.showTemplateId : "-")
                        + " tileBox=" + geom(box) + " pageBox=" + geom(pageBox)
                        + " staged='" + String(raw.title ?? "") + "' engine=" + JSON.stringify(LiveOutputService.stagedSlideRaw ? "" : ""))
        }
        onTriggered: {
            const center = SelfTest.findItem("selfTestShowCenter")
            if (selfTestStyleShows.phase === 0) {
                const hit = ShowService.libraryShows.find((s) => {
                    const c = String(s.category ?? "")
                    return c !== "Dynamic shows" && c !== "Converted history"
                })
                if (!hit) {
                    if (++selfTestStyleShows.tries < 30) return
                    console.log("[SELFTEST-STYLESHOWS] result=no-show"); selfTestStyleShows.stop(); Qt.callLater(SelfTest.quit); return
                }
                showScreen.showShowOnCenterPage(String(hit.path), String(hit.name), String(hit.category ?? ""))
                selfTestStyleShows.showCat = String(hit.category ?? "")
                console.log("[SELFTEST-STYLESHOWS] opened '" + hit.name + "' category=" + hit.category)
                selfTestStyleShows.phase = 1
                return
            }
            if (selfTestStyleShows.phase === 1) {
                if (!center || !center.show || (center.slides || []).length === 0) return
                // (VGR_STYLESHOWS_TEST=ndi: the first NDI output's own style — the Lower Third — else the active one)
                let target = OutputListModel.activeIndex()
                if (String(SelfTestStyleShows).indexOf("ndi") === 0)
                    for (let i = 0; i < OutputListModel.rowCount(); ++i)
                        if (String(OutputListModel.getOutput(i).kind) === "NDI" && OutputListModel.getOutput(i).isEnabled === true) {
                            target = i
                            break
                        }
                selfTestStyleShows.styleId = String(OutputListModel.getOutput(target).styleId ?? "")
                console.log("[SELFTEST-STYLESHOWS] output '" + OutputListModel.getOutput(target).name + "' style " + selfTestStyleShows.styleId)
                selfTestStyleShows.styleRow = StyleListModel.rowForId(selfTestStyleShows.styleId)
                selfTestStyleShows.original = String(StyleListModel.getStyle(selfTestStyleShows.styleRow).familyTemplateShows ?? "")
                center.takeSlideLive(0, (center.playSlides || [])[0], null)
                Qt.callLater(() => LiveOutputService.goLive())   // (on air: what NDI sends)
                selfTestStyleShows.phase = 2
                return
            }
            if (selfTestStyleShows.phase === 2) {
                selfTestStyleShows.report("before")
                console.log("[SELFTEST-STYLESHOWS] grab before")
                selfTestStyleShows.phase = 21   // (the grab gets its own beat before anything changes)
                return
            }
            if (selfTestStyleShows.phase === 21 && String(SelfTestStyleShows).indexOf("cat") >= 0) {
                // (VGR_STYLESHOWS_TEST=ndi-cat: the show's CATEGORY gets its own template on this style, override
                // on; phase 3 then swaps that category template while on air — the case whose scene id stood still)
                const entries = StyleListModel.getStyle(selfTestStyleShows.styleRow).showCategoryTemplates || []
                selfTestStyleShows.savedCategories = entries.map((e) => Object.assign({}, e))
                const mine = entries.filter((e) => String(e.category) !== selfTestStyleShows.showCat)
                mine.push({ category: selfTestStyleShows.showCat, templateKey: "tpl-lower_third", overrideEnabled: true })
                StyleListModel.setShowCategoryTemplates(selfTestStyleShows.styleRow, mine)
                console.log("[SELFTEST-STYLESHOWS] category '" + selfTestStyleShows.showCat + "' template -> tpl-lower_third (override on)")
                selfTestStyleShows.phase = 22
                return
            }
            if (selfTestStyleShows.phase === 3 && String(SelfTestStyleShows).indexOf("cat") >= 0) {
                const entries = (StyleListModel.getStyle(selfTestStyleShows.styleRow).showCategoryTemplates || [])
                    .map((e) => String(e.category) === selfTestStyleShows.showCat
                         ? { category: e.category, templateKey: "tpl-lower_third_white", overrideEnabled: true } : e)
                StyleListModel.setShowCategoryTemplates(selfTestStyleShows.styleRow, entries)
                console.log("[SELFTEST-STYLESHOWS] category '" + selfTestStyleShows.showCat + "' template -> tpl-lower_third_white (no retake)")
                selfTestStyleShows.phase = 4
                return
            }
            if (selfTestStyleShows.phase === 21 && String(SelfTestStyleShows).indexOf("edit") >= 0) {
                // (VGR_STYLESHOWS_TEST=ndi-edit: the style keeps its template; the TEMPLATE'S OWN DESIGN is edited —
                // its text block lifted 400 px — through the call the Edit screen saves with)
                const d = TemplateLibraryService.design(selfTestStyleShows.original)
                selfTestStyleShows.savedDesign = d
                const blocks = (d.blocks || []).map((b) => {
                    const c = Object.assign({}, b)
                    if (String(c.kind) === "text")
                        c.y = Number(c.y) - 400
                    return c
                })
                const ok = TemplateLibraryService.setDesignBlocks(selfTestStyleShows.original, String(d.background ?? ""), blocks)
                console.log("[SELFTEST-STYLESHOWS] template " + selfTestStyleShows.original + " edited (text lifted 400) ok=" + ok
                            + " locked=" + d.locked + " isDefault=" + d.isDefault)
                selfTestStyleShows.phase = 22
                return
            }
            if (selfTestStyleShows.phase === 21) {
                const other = selfTestStyleShows.original === "tpl-lower_third" ? "tpl-big" : "tpl-lower_third"
                StyleListModel.setFamilyTemplateKey(selfTestStyleShows.styleRow, "shows", other)
                console.log("[SELFTEST-STYLESHOWS] style " + selfTestStyleShows.styleId + " Shows template -> " + other)
                selfTestStyleShows.phase = 22
                return
            }
            if (selfTestStyleShows.phase === 22) {   // (the change alone, nothing taken again)
                selfTestStyleShows.report("changed")
                console.log("[SELFTEST-STYLESHOWS] grab changed")
                selfTestStyleShows.phase = 3
                return
            }
            if (selfTestStyleShows.phase === 3) {
                // (VGR_STYLESHOWS_TEST=ndi-nogo: taken again while already on air, no Go Live press)
                center.takeSlideLive(0, (center.playSlides || [])[0], null)   // (taken again, as the operator did)
                if (String(SelfTestStyleShows).indexOf("nogo") < 0)
                    Qt.callLater(() => LiveOutputService.goLive())
                selfTestStyleShows.phase = 4
                return
            }
            if (selfTestStyleShows.phase === 4) {
                selfTestStyleShows.report("after ")
                console.log("[SELFTEST-STYLESHOWS] grab after")
                selfTestStyleShows.phase = 5
                return
            }
            if (selfTestStyleShows.phase === 5) {   // (a beat for the NDI grab, then the style as it was)
                if (selfTestStyleShows.savedCategories !== null)
                    StyleListModel.setShowCategoryTemplates(selfTestStyleShows.styleRow, selfTestStyleShows.savedCategories)
                const saved = selfTestStyleShows.savedDesign
                if (saved && saved.id)
                    TemplateLibraryService.setDesignBlocks(String(saved.id), String(saved.background ?? ""), saved.blocks || [])
                StyleListModel.setFamilyTemplateKey(selfTestStyleShows.styleRow, "shows", selfTestStyleShows.original)
                selfTestStyleShows.phase = 6
                return
            }
            selfTestStyleShows.stop()
            Qt.callLater(SelfTest.quit)
        }
    }

    // ---- THE TEMPLATE ROW'S PENCIL OPENS THE TEMPLATE THE ROW NAMES (VGR_SELFTEST=1 VGR_TEMPLATEEDIT_TEST=1).
    // For The Table and Scripture: what the row shows and holds, then the pencil's own signal, then which design
    // the Edit screen actually opened.
    Timer {
        id: selfTestTemplateEdit
        running: typeof SelfTestTemplateEdit !== "undefined" && SelfTestTemplateEdit
        interval: 1500
        repeat: true
        property int step: 0
        readonly property var panes: ["selfTestTablePane", "selfTestScripturePane"]
        onTriggered: {
            const which = Math.floor(selfTestTemplateEdit.step / 2)
            if (which >= selfTestTemplateEdit.panes.length) {
                selfTestTemplateEdit.stop()
                Qt.callLater(SelfTest.quit)
                return
            }
            const pane = SelfTest.findItem(selfTestTemplateEdit.panes[which])
            if (!pane || !pane.adapter)
                return
            if (selfTestTemplateEdit.step % 2 === 0) {
                console.log("[SELFTEST-TPLEDIT] " + selfTestTemplateEdit.panes[which]
                            + " row='" + pane.templateRowText + "' effective=" + pane.effectiveTemplateId
                            + " own=" + pane.templateId + " (" + pane.templateName + ")"
                            + " fromStyle=" + pane.outputStyleTemplateId + " styleWins=" + pane.templateFromOutputStyle)
                pane.templateEditRequested(pane.effectiveTemplateId)
            } else {
                const opened = editScreen.session.designId
                const d = opened !== "" ? TemplateLibraryService.design(opened) : ({})
                console.log("[SELFTEST-TPLEDIT]    -> editor opened designId=" + opened + " name='" + (d.name ?? "")
                            + "' view=" + window.currentView)
                editScreen.closeDesign()
                window.currentView = "show"
            }
            ++selfTestTemplateEdit.step
        }
    }

    // ---- MAX WORDS RE-SPLITS THE TABLE AT ONCE (VGR_SELFTEST=1 VGR_MAXWORDS_TEST=1, with a table walk opening
    // a sermon). Counts the open sermon's divided paragraphs, sets "Max words per slide" to 20 and then 120,
    // counts again after each, and puts the operator's own number back. Each change must re-cut the rows
    // without "Divide long paragraphs" being switched off and on.
    Timer {
        id: selfTestMaxWords
        running: typeof SelfTestMaxWords !== "undefined" && String(SelfTestMaxWords) !== ""
        interval: 1000
        repeat: true
        property int phase: 0
        property double phaseAt: 0
        property var original: undefined
        function counts() {
            const pane = SelfTest.findItem("selfTestTablePane")
            const rows = pane ? (pane.chapterVerses || []) : []
            let divided = 0, pieces = 0
            for (const r of rows)
                if (r.split && r.split.length > 0) { ++divided; pieces += r.split.length }
            // (the slide ON AIR: its words must stay within the budget after every change)
            const air = LiveOutputService.onAirSlideRaw || ({})
            let airText = String(air.body ?? "")
            if (airText === "")
                for (const b of (air.blocks || []))
                    if (String(b.kind ?? "") === "text" && String(b.bind ?? "") !== "ref")
                        airText += " " + String(b.text ?? "")
            const airWords = (airText.match(/\S+/g) || []).length
            const previewSlide = pane && pane.currentPreviewSlide ? pane.currentPreviewSlide : null
            let previewText = previewSlide ? String(previewSlide.body ?? "") : ""
            if (previewText === "" && previewSlide)
                for (const b of (previewSlide.blocks || []))
                    if (String(b.kind ?? "") === "text" && String(b.bind ?? "") !== "ref")
                        previewText += " " + String(b.text ?? "")
            return "words=" + SettingsService.values["table.wordsPerSlide"]
                   + " divide=" + SettingsService.values["table.splitLongVerses"]
                   + " rows=" + rows.length + " dividedRows=" + divided + " pieces=" + pieces
                   + " previewSlides=" + (pane ? (pane.previewSlides || []).length : -1)
                   + " previewWords=" + (previewText.match(/\S+/g) || []).length
                   + " live=" + LiveOutputService.live + " scroll=" + LiveOutputService.scrollMode
                   + " onAirWords=" + airWords + " onAir='" + String(LiveOutputService.onAirTitle) + "'"
        }
        onTriggered: {
            const now = Date.now()
            const since = now - selfTestMaxWords.phaseAt
            const next = (p) => { selfTestMaxWords.phase = p; selfTestMaxWords.phaseAt = now }
            const pane = SelfTest.findItem("selfTestTablePane")
            if (selfTestMaxWords.phase === 0) {
                if (!(pane && pane.book && (pane.chapterVerses || []).length > 0))
                    return
                selfTestMaxWords.original = SettingsService.values["table.wordsPerSlide"]
                if (SettingsService.values["table.splitLongVerses"] !== true)
                    SettingsService.setValue("table.splitLongVerses", true)
                if (String(SelfTestMaxWords) === "live") {
                    // On air in Slide mode with the sermon's longest paragraph (the one a budget divides most).
                    let longest = null, most = 0
                    for (const r of (pane.chapterVerses || [])) {
                        const n = (String(r.text ?? "").match(/\S+/g) || []).length
                        if (n > most) { most = n; longest = r }
                    }
                    LiveOutputService.scrollMode = false
                    if (longest) {
                        pane.selected = [Number(longest.number)]
                        pane.playPicked()
                        Qt.callLater(() => LiveOutputService.goLive())   // (▶ stages; Go Live puts it on air)
                        console.log("[SELFTEST-MAXWORDS] live with paragraph " + longest.number + " (" + most + " words)")
                    }
                }
                next(1)
                return
            }
            if (String(SelfTestMaxWords) === "live" && LiveOutputService.scrollMode)
                LiveOutputService.scrollMode = false   // (the soak flips it now and then: this probe is Slide mode)
            if (selfTestMaxWords.phase === 1 && since >= 4000) {
                console.log("[SELFTEST-MAXWORDS] start   " + selfTestMaxWords.counts())
                SettingsService.setValue("table.wordsPerSlide", 20)
                next(2)
                return
            }
            if (selfTestMaxWords.phase === 2 && since >= 4000) {
                console.log("[SELFTEST-MAXWORDS] at 20   " + selfTestMaxWords.counts())
                SettingsService.setValue("table.wordsPerSlide", 120)
                next(3)
                return
            }
            if (selfTestMaxWords.phase === 3 && since >= 4000) {
                console.log("[SELFTEST-MAXWORDS] at 120  " + selfTestMaxWords.counts())
                if (selfTestMaxWords.original !== undefined)
                    SettingsService.setValue("table.wordsPerSlide", selfTestMaxWords.original)
                next(4)
                return
            }
            if (selfTestMaxWords.phase === 4 && since >= 4000) {
                console.log("[SELFTEST-MAXWORDS] back   " + selfTestMaxWords.counts())
                selfTestMaxWords.stop()
                Qt.callLater(SelfTest.quit)
            }
        }
    }

    // (the char the reading is at, 400 ms after a switch — once the new style's table has placed the line —
    // against the char just before it: a soak press may land in between, so within one line's chars is fine)
    Timer {
        id: ndiReCharLater
        interval: 400
        property string tag: ""
        property int before: -1
        function report(t, b) { ndiReCharLater.tag = t; ndiReCharLater.before = b; ndiReCharLater.restart() }
        onTriggered: {
            const after = LiveOutputService.readingPassageChar()
            console.log("[SELFTEST-NDIRE] char " + ndiReCharLater.tag + ": " + ndiReCharLater.before + " -> "
                        + after + " (moved " + (after - ndiReCharLater.before) + ")")
        }
    }

    // ---- NDI OFF AND ON AGAIN WHILE A SCROLL WALK IS LIVE (VGR_SELFTEST=1 VGR_NDIREENABLE_TEST=1, with a
    // ~soak table walk keeping it walking). Logs the NDI output's own Scroll column — its solved size, its
    // line table and how many lines its box holds — and the active style's, before the switch-off and after
    // the switch back on; "[SELFTEST-NDIRE] grab <phase>" tells tools/selftest/run_ndi_reenable.sh when to
    // photograph the NDI picture. After the switch back on the NDI output must look and walk as before.
    Timer {
        id: selfTestNdiReenable
        running: typeof SelfTestNdiReenable !== "undefined" && String(SelfTestNdiReenable) !== ""
        interval: 1000
        repeat: true
        property int phase: 0
        property double phaseAt: 0
        property int ndiRow: -1
        property int originalActive: -1
        function note(tag) {
            const out = OutputListModel.getOutput(selfTestNdiReenable.ndiRow)
            const style = String(out.styleId ?? "")
            console.log("[SELFTEST-NDIRE] " + tag + " activeRow=" + OutputListModel.activeIndex()
                        + " ndi='" + out.name + "' active=" + out.active + " enabled=" + out.isEnabled
                        + " style=" + style + " (" + out.styleName + ")"
                        + " columnPx=" + LiveOutputService.readingColumnPxFor(style)
                        + " runLines=" + LiveOutputService.readingRunLineCount(style)
                        + " boxLines=" + LiveOutputService.readingVisibleLinesFor(style)
                        + " | active columnPx=" + LiveOutputService.readingColumnPxFor("")
                        + " runLines=" + LiveOutputService.readingRunLineCount("")
                        + " boxLines=" + LiveOutputService.readingVisibleLinesFor("")
                        + " scroll=" + LiveOutputService.scrollMode + " live=" + LiveOutputService.live
                        + " abs=" + LiveOutputService.readingAbsoluteLine.toFixed(2))
        }
        onTriggered: {
            const now = Date.now()
            const since = now - selfTestNdiReenable.phaseAt
            const next = (p) => { selfTestNdiReenable.phase = p; selfTestNdiReenable.phaseAt = now }
            if (selfTestNdiReenable.phase === 0) {
                // Wait for a live walk in Scroll mode.
                if (!(LiveOutputService.live && LiveOutputService.scrollMode
                      && String(LiveOutputService.readingFlowText) !== ""))
                    return
                for (let i = 0; i < OutputListModel.rowCount(); ++i)
                    if (String(OutputListModel.getOutput(i).kind) === "NDI" && OutputListModel.getOutput(i).isEnabled === true)
                        selfTestNdiReenable.ndiRow = i
                if (selfTestNdiReenable.ndiRow < 0) {
                    console.log("[SELFTEST-NDIRE] result=no-ndi-output")
                    selfTestNdiReenable.stop()
                    Qt.callLater(SelfTest.quit)
                    return
                }
                selfTestNdiReenable.originalActive = OutputListModel.activeIndex()
                if (String(SelfTestNdiReenable) === "active") {
                    OutputListModel.setActive(selfTestNdiReenable.ndiRow)
                    console.log("[SELFTEST-NDIRE] made the NDI output active (was row " + selfTestNdiReenable.originalActive + ")")
                }
                next(1)
                return
            }
            if (selfTestNdiReenable.phase === 1 && since >= 8000) {
                selfTestNdiReenable.note("before")
                console.log("[SELFTEST-NDIRE] grab before")
                next(2)
                return
            }
            if (selfTestNdiReenable.phase === 2 && since >= 4000) {
                // (the char the reading is at, the instant before and after: it must not move)
                const charBefore = LiveOutputService.readingPassageChar()
                const switched = OutputListModel.setEnabled(selfTestNdiReenable.ndiRow, false)
                console.log("[SELFTEST-NDIRE] switching off: " + switched + " char " + charBefore)
                ndiReCharLater.report("off", charBefore)
                selfTestNdiReenable.note("off")
                next(3)
                return
            }
            if (selfTestNdiReenable.phase === 3 && since >= 4000) {
                const charBefore = LiveOutputService.readingPassageChar()
                const switched = OutputListModel.setEnabled(selfTestNdiReenable.ndiRow, true)
                console.log("[SELFTEST-NDIRE] switching on: " + switched + " char " + charBefore)
                ndiReCharLater.report("on", charBefore)
                selfTestNdiReenable.note("on")
                next(4)
                return
            }
            if (selfTestNdiReenable.phase === 4 && since >= 8000) {
                selfTestNdiReenable.note("after")
                console.log("[SELFTEST-NDIRE] grab after")
                next(5)
                return
            }
            if (selfTestNdiReenable.phase === 5 && since >= 5000) {
                if (selfTestNdiReenable.originalActive >= 0
                        && OutputListModel.activeIndex() !== selfTestNdiReenable.originalActive)
                    OutputListModel.setActive(selfTestNdiReenable.originalActive)   // (the roster as it was)
                console.log("[SELFTEST-NDIRE] done")
                selfTestNdiReenable.stop()
                Qt.callLater(SelfTest.quit)
            }
        }
    }
}
