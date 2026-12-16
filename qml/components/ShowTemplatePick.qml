import QtQuick
import VGRPresenterUI

// WHICH TEMPLATE LAYS OUT A SHOW: one rule, for every place that shows or names it (the Show Center that
// draws the show, the Edit header that names its template). In order:
//   1. a show in "Dynamic shows" has NO template (it goes on air exactly as drawn),
//   2. the active output style's template for the show's category,
//   3. the template picked for the category in the Shows tab (session.showsCategoryTemplates),
//   4. the Shows default template (shows.defaultTemplate),
//   5. the active output style's Shows template.
Item {
    id: root
    visible: false
    width: 0
    height: 0

    // The show's library category ("" = Unlabeled); `active` false = not a show (no dynamic rule, no
    // output-style category template).
    property string category: ""
    property bool active: true

    property int styleRevision: 0
    property int catalogRevision: 0
    Connections {
        target: OutputListModel
        function onActiveStyleChanged() { root.styleRevision++ }
    }
    Connections {
        target: TemplateLibraryService
        function onChanged() { root.catalogRevision++ }
    }

    readonly property bool isDynamic: root.active && root.category === "Dynamic shows"
    readonly property string outputStyleTemplateId: {
        Deps.on(root.styleRevision)   // (a bare read is dropped when this compiles — Deps.qml)
        return OutputListModel.activeStyleTemplateId("shows")
    }
    function categoryTemplatePick(category, picks) {
        const exact = String(picks[category] ?? "")
        if (exact !== "") return exact
        const wanted = String(category).trim().toLowerCase()
        for (const key in picks)
            if (String(key).trim().toLowerCase() === wanted)
                return String(picks[key] ?? "")
        return ""
    }
    readonly property string categoryTemplateOverrideId: {
        const raw = SettingsService.values["session.showsCategoryTemplates"]
        let picks = ({})
        try { picks = raw ? JSON.parse(String(raw)) : ({}) } catch (e) {
            console.warn("ShowTemplatePick: the Shows category templates could not be read — " + e)
        }
        // (a saved pick made for something else counts as none; the revision re-reads it when the library changes)
        Deps.on(root.catalogRevision)
        const categoryTemplate = root.category !== ""
            ? TemplateLibraryService.usable(root.categoryTemplatePick(root.category, picks), "shows") : ""
        if (categoryTemplate !== "") return categoryTemplate
        return TemplateLibraryService.usable(String(SettingsService.values["shows.defaultTemplate"] ?? ""), "shows")
    }
    readonly property string outputCategoryTemplateId: {
        Deps.on(root.styleRevision)
        return root.active ? OutputListModel.activeStyleShowCategoryTemplateId(root.category) : ""
    }
    // (Not a show: no category template of the output style, the rest as for a show — as ShowCenter always had it.)
    readonly property string templateId: root.isDynamic ? ""
        : (root.outputCategoryTemplateId !== ""
           ? root.outputCategoryTemplateId
           : (root.categoryTemplateOverrideId !== "" ? root.categoryTemplateOverrideId : root.outputStyleTemplateId))
    // The template's own name ("" when the show has none, or the id is not in the library).
    readonly property string templateName: {
        root.catalogRevision
        if (root.templateId === "")
            return ""
        try {
            const design = TemplateLibraryService.design(root.templateId)
            return design && design.id ? String(design.name ?? "") : ""
        } catch (e) {
            return ""
        }
    }
}
