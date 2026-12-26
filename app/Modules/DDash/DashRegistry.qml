pragma Singleton

import QtQuick
import Quickshell
import qs.Common
import qs.Services
import "utils/options.js" as Options
import "../../Common/GridLayout.js" as GridUtils

Singleton {
    id: root

    readonly property string pluginPrefix: "plugin_"
    readonly property string overviewId: "overview"
    readonly property string defaultTabId: visibleTabIds[0] ?? ""
    readonly property string widgetsKey: "widgets"

    readonly property var toneChoices: [
        {
            "value": "",
            "text": I18n.tr("Surface")
        },
        {
            "value": "primary",
            "text": I18n.tr("Primary")
        },
        {
            "value": "secondary",
            "text": I18n.tr("Secondary")
        },
        {
            "value": "tertiary",
            "text": I18n.tr("Tertiary")
        }
    ]

    function toggle(key, text, def, description) {
        return {
            "key": key,
            "text": text,
            "type": "toggle",
            "def": def,
            "description": description ?? ""
        };
    }

    function choice(key, text, def, choices, previewFonts = false) {
        return {
            "key": key,
            "text": text,
            "type": "choice",
            "def": def,
            "choices": choices,
            "previewFonts": previewFonts
        };
    }

    function number(key, text, def, min, max, step, unit) {
        return {
            "key": key,
            "text": text,
            "type": "number",
            "def": def,
            "min": min,
            "max": max,
            "step": step ?? 1,
            "unit": unit ?? ""
        };
    }

    function slider(key, text, def, min, max, step, minimumLabel) {
        return Object.assign(number(key, text, def, min, max, step), {
            "type": "slider",
            "minimumLabel": minimumLabel ?? ""
        });
    }

    function toneOption(def = "") {
        return choice("tone", I18n.tr("Tone", "noun, dashboard widget color tone option label"), def, toneChoices);
    }

    function cardOnly(spec) {
        return Object.assign(spec, {
            "cardOnly": true
        });
    }

    function panelOptions(tab) {
        return [Object.assign(number("panelColumns", I18n.tr("Panel width (columns)"), DashMetrics.defaultGridColumns, DashMetrics.minimumGridColumns, DashMetrics.maximumGridColumns), {
                "settingsOnly": true
            }), Object.assign(number("panelRows", I18n.tr("Panel height (rows)"), DashMetrics.defaultRowsForTab(tab), DashMetrics.minimumTabRows, DashMetrics.maximumGridRows), {
                "settingsOnly": true
            })];
    }

    readonly property var builtins: [
        {
            "id": "media",
            "category": "media",
            "text": I18n.tr("Media", "dashboard media player tab name"),
            "icon": "music_note",
            "description": I18n.tr("Now playing and media controls"),
            "tab": {
                "source": Qt.resolvedUrl("MediaPlayerTab.qml"),
                "async": true,
                "sizeToContent": true
            },
            "card": {
                "source": Qt.resolvedUrl("Overview/MediaOverviewCard.qml"),
                "w": 2,
                "h": 1,
                "minW": 1,
                "minH": 1
            },
            "options": [choice("playerStyle", I18n.tr("Player style"), MediaOptions.defaultPlayerStyle, MediaOptions.playerStyles), choice("artStyle", I18n.tr("Artwork"), MediaOptions.defaultArtStyle, [
                    {
                        "value": "cookie",
                        "text": I18n.tr("Rotating Cookie", "Album artwork shape")
                    },
                    {
                        "value": "squircle",
                        "text": I18n.tr("Swaying Square", "Album artwork shape")
                    },
                    {
                        "value": "disc",
                        "text": I18n.tr("Spinning Record", "Album artwork shape that turns like a vinyl record")
                    },
                    {
                        "value": "rounded",
                        "text": I18n.tr("Rounded")
                    },
                    {
                        "value": "fit",
                        "text": I18n.tr("Rounded fit", "Album artwork shape that scales to fit the image aspect ratio")
                    },
                    {
                        "value": "circle",
                        "text": I18n.tr("Circle")
                    },
                    {
                        "value": "square",
                        "text": I18n.tr("Soft square", "Album artwork shape")
                    },
                    {
                        "value": "slanted",
                        "text": I18n.tr("Slanted", "Album artwork shape")
                    }
                ]), choice("titleFont", I18n.tr("Title font"), MediaOptions.defaultTitleFont, Theme.fontChoices, true), toggle("cardBackgrounds", I18n.tr("Card backgrounds", "Media player option that draws the title and controls on filled cards"), MediaOptions.defaults.cardBackgrounds, I18n.tr("Bento style only", "Hint under a media player option that only affects the Bento player style")), toggle("seekbar", I18n.tr("Show seekbar"), MediaOptions.defaults.seekbar), toggle("waveProgress", I18n.tr("Wave progress bars"), MediaOptions.defaults.waveProgress), toggle("albumArtBackdrop", I18n.tr("Album art backdrop"), MediaOptions.defaults.albumArtBackdrop), toggle("albumArtAccent", I18n.tr("Use album art accent"), MediaOptions.defaults.albumArtAccent), toggle("animatedArt", I18n.tr("Apple Music animated covers"), MediaOptions.defaults.animatedArt, I18n.tr("Sends the playing artist and album name to Apple")), toggle("lyrics", I18n.tr("Lyrics", "Media player lyrics button"), MediaOptions.defaults.lyrics, I18n.tr("Sends the playing track, artist and album name to enabled lyrics providers")), toggle("smoothLyrics", I18n.tr("Smooth lyrics highlight", "Media player option that fills each sung word gradually instead of highlighting it at once"), MediaOptions.defaults.smoothLyrics)]
        }
    ]

    readonly property var pluginEntries: []

    readonly property var entries: {
        return builtins.map(e => e.card ? Object.assign({}, e, {
                "card": Object.assign({
                    "text": e.text,
                    "icon": e.icon,
                    "minW": 1,
                    "minH": 1,
                    "maxW": DashMetrics.gridColumns,
                    "maxH": DashMetrics.maximumCardRows
                }, e.card)
            }) : e).concat(pluginEntries).map(e => e.tab ? Object.assign({}, e, {
                "options": (e.options ?? []).concat(panelOptions(e.tab))
            }) : e);
    }

    readonly property var tabEntries: {
        const known = entries.filter(e => e.tab || e.action);
        const result = [];
        const seen = {};
        for (const tab of SettingsData.getDashTabs()) {
            const def = known.find(k => k.id === tab.id);
            if (!def || seen[tab.id])
                continue;
            seen[tab.id] = true;
            result.push(Object.assign({
                "enabled": tab.enabled
            }, def));
        }
        for (const def of known) {
            if (seen[def.id])
                continue;
            result.push(Object.assign({
                "enabled": true
            }, def));
        }
        return result;
    }
    readonly property var tabIds: tabEntries.filter(e => !e.action && e.available !== false).map(e => e.id)
    readonly property int widestPanelColumns: Math.max(DashMetrics.defaultGridColumns, ...tabIds.map(id => DashMetrics.panelColumnsFor(id)))
    readonly property var navigationIds: tabEntries.filter(e => e.available !== false && e.enabled).map(e => e.id)
    readonly property var visibleTabIds: tabEntries.filter(e => !e.action && e.available !== false && e.enabled).map(e => e.id)
    readonly property var tabBarModel: navigationIds.map(id => {
        const e = entry(id);
        return {
            "icon": e.icon,
            "text": e.text,
            "action": e.action === true
        };
    })

    readonly property var cardEntries: entries.filter(e => e.card)
    readonly property var cardCategories: [
        {
            "id": "user",
            "title": I18n.tr("User"),
            "icon": "account_circle"
        },
        {
            "id": "time",
            "title": I18n.tr("Time"),
            "icon": "schedule"
        },
        {
            "id": "system",
            "title": I18n.tr("System"),
            "icon": "dns"
        },
        {
            "id": "media",
            "title": I18n.tr("Media"),
            "icon": "music_note"
        },
        {
            "id": "weather",
            "title": I18n.tr("Weather"),
            "icon": "wb_sunny"
        },
        {
            "id": "plugins",
            "title": I18n.tr("Plugins"),
            "icon": "extension"
        }
    ]
    readonly property var placed: Array.isArray(SettingsData.dashCards) ? SettingsData.dashCards : []
    readonly property var addableCards: cardEntries.filter(e => e.available !== false && (e.card.allowMultiple === true || !placed.some(c => c.id === e.id)))

    function pluginOption(pluginId, raw) {
        if (!raw || typeof raw.key !== "string" || raw.key === "" || raw.key === widgetsKey)
            return null;
        const spec = pluginOptionSpec(pluginId, raw);
        if (spec && raw.cardOnly === true)
            return cardOnly(spec);
        return spec;
    }

    function pluginOptionSpec(pluginId, raw) {
        const text = I18n.trFor(pluginId, raw.text ?? raw.key);
        switch (raw.type) {
        case "toggle":
            return toggle(raw.key, text, raw.def === true, typeof raw.description === "string" ? I18n.trFor(pluginId, raw.description) : "");
        case "choice":
            {
                const choices = (Array.isArray(raw.choices) ? raw.choices : []).filter(c => c && typeof c.value === "string").map(c => ({
                            "value": c.value,
                            "text": I18n.trFor(pluginId, c.text ?? c.value)
                        }));
                if (choices.length === 0)
                    return null;
                const def = choices.some(c => c.value === raw.def) ? raw.def : choices[0].value;
                return choice(raw.key, text, def, choices);
            }
        case "number":
            {
                const min = Number.isFinite(raw.min) ? raw.min : 0;
                const max = Math.max(min, Number.isFinite(raw.max) ? raw.max : 100);
                const def = Number.isFinite(raw.def) ? Math.max(min, Math.min(max, raw.def)) : min;
                return number(raw.key, text, def, min, max, Number.isFinite(raw.step) && raw.step > 0 ? raw.step : 1, typeof raw.unit === "string" ? raw.unit : "");
            }
        }
        return null;
    }

    function optionSpecs(id) {
        return entry(id)?.options ?? [];
    }

    function sheetOptionSpecs(id, tabScope = false) {
        return optionSpecs(id).filter(spec => spec.settingsOnly !== true && !(tabScope && spec.cardOnly === true));
    }

    function hasOptions(id, tabScope = false) {
        return sheetOptionSpecs(id, tabScope).length > 0;
    }

    function instanceIndex(id, instanceId) {
        return placed.findIndex(c => c.id === id && c.instanceId === instanceId);
    }

    function storedOptions(id, instanceId = "") {
        if (instanceId !== "") {
            const options = placed[instanceIndex(id, instanceId)]?.options;
            return options && typeof options === "object" && !Array.isArray(options) ? options : {};
        }
        const all = SettingsData.dashOptions;
        if (!all || typeof all !== "object")
            return {};
        const mine = all[id];
        return mine && typeof mine === "object" ? mine : {};
    }

    function hasStoredOptions(id, instanceId = "") {
        const stored = storedOptions(id, instanceId);
        return optionSpecs(id).some(spec => spec.key in stored);
    }

    function resolvedOptions(id, stored = storedOptions(id)) {
        const out = {};
        for (const spec of optionSpecs(id))
            out[spec.key] = optionValue(spec, stored[spec.key]);
        return out;
    }

    function optionValue(spec, value) {
        return Options.value(spec, value);
    }

    function option(id, key, instanceId = "") {
        return resolvedOptions(id, storedOptions(id, instanceId))[key];
    }

    function setOption(id, key, value, instanceId = "") {
        setOptions(id, {
            [key]: value
        }, instanceId);
    }

    function savePlacementField(index, field, value) {
        const cards = placed.slice();
        const card = Object.assign({}, cards[index]);
        if (value === undefined)
            delete card[field];
        else
            card[field] = value;
        cards[index] = card;
        SettingsData.set("dashCards", cards);
    }

    function saveOptions(id, mine, instanceId) {
        const empty = Object.keys(mine).length === 0;
        if (instanceId !== "") {
            const index = instanceIndex(id, instanceId);
            if (index >= 0)
                savePlacementField(index, "options", empty ? undefined : mine);
            return;
        }
        const all = Object.assign({}, SettingsData.dashOptions ?? {});
        if (empty)
            delete all[id];
        else
            all[id] = mine;
        SettingsData.set("dashOptions", all);
    }

    // A card without an instance id (written by hand) is the first such card of its kind.
    function configIndex(id, instanceId) {
        return instanceId ? instanceIndex(id, instanceId) : placed.findIndex(c => c?.id === id && !c.instanceId);
    }

    function cardConfig(id, instanceId) {
        const config = placed[configIndex(id, instanceId)]?.config;
        return config && typeof config === "object" && !Array.isArray(config) ? config : {};
    }

    function hasCardConfig(id, instanceId) {
        return Object.keys(cardConfig(id, instanceId)).length > 0;
    }

    function newInstanceId() {
        return Date.now().toString(36) + Math.random().toString(36).substring(2);
    }

    // False when the copy doesn't fit the largest dash.
    function duplicateCard(id, instanceId) {
        const cards = placed.slice();
        const source = cards.find(c => c.id === id && c.instanceId === instanceId);
        if (!source)
            return false;
        const size = GridUtils.fitNewCard(cards, DashMetrics.gridColumns, DashMetrics.maximumGridRows, id, {
            "w": source.w,
            "h": source.h
        }, minSize(id), isCardAvailable);
        if (!size)
            return false;
        const copy = JSON.parse(JSON.stringify(source));
        copy.instanceId = newInstanceId();
        copy.w = size.w;
        copy.h = size.h;
        cards.push(copy);
        SettingsData.set("dashCards", cards);
        return true;
    }

    function setCardConfig(id, instanceId, values) {
        const index = configIndex(id, instanceId);
        if (index < 0)
            return;
        const current = cardConfig(id, instanceId);
        const next = Object.assign({}, current, JSON.parse(JSON.stringify(values)));
        if (JSON.stringify(next) !== JSON.stringify(current))
            savePlacementField(index, "config", next);
    }

    function resetCardConfig(id, instanceId) {
        const index = configIndex(id, instanceId);
        if (index >= 0 && "config" in placed[index])
            savePlacementField(index, "config", undefined);
    }

    function setOptions(id, values, instanceId = "") {
        const specs = optionSpecs(id);
        const mine = Object.assign({}, storedOptions(id, instanceId));
        let changed = false;
        for (const key in values) {
            const spec = specs.find(s => s.key === key);
            if (!spec)
                continue;
            const value = optionValue(spec, values[key]);
            if (value === (key in mine ? mine[key] : spec.def))
                continue;
            if (value === spec.def)
                delete mine[key];
            else
                mine[key] = value;
            changed = true;
        }
        if (changed)
            saveOptions(id, mine, instanceId);
    }

    function setPanelSize(id, columns, rows) {
        setOptions(id, {
            "panelColumns": columns,
            "panelRows": rows
        });
    }

    function resetPanelSize(id) {
        const stored = storedOptions(id);
        if (!("panelColumns" in stored) && !("panelRows" in stored))
            return;
        setPanelSize(id, DashMetrics.defaultGridColumns, DashMetrics.defaultRowsFor(id));
    }

    function resetOptions(id, instanceId = "") {
        if (!hasStoredOptions(id, instanceId))
            return;
        const mine = Object.assign({}, storedOptions(id, instanceId));
        for (const spec of optionSpecs(id))
            delete mine[spec.key];
        saveOptions(id, mine, instanceId);
    }

    function widgetLayout(id) {
        const value = storedOptions(id)[widgetsKey];
        return Array.isArray(value) ? value : null;
    }

    function setWidgetLayout(id, widgets) {
        if (!entry(id))
            return;
        const all = Object.assign({}, SettingsData.dashOptions ?? {});
        const mine = Object.assign({}, storedOptions(id));
        if (widgets === null)
            delete mine[widgetsKey];
        else
            mine[widgetsKey] = widgets;
        if (Object.keys(mine).length === 0)
            delete all[id];
        else
            all[id] = mine;
        SettingsData.set("dashOptions", all);
    }

    function clampCell(value, max, fallback) {
        const n = Number(value);
        if (!Number.isInteger(n))
            return fallback;
        return Math.max(1, Math.min(max, n));
    }

    function entry(id) {
        return entries.find(e => e.id === id) ?? null;
    }

    function isAction(id) {
        return entry(id)?.action === true;
    }

    function hasTab(id) {
        return tabIds.includes(id);
    }

    function isSelectable(id) {
        return visibleTabIds.includes(id);
    }

    // Only the first build of a tab or card compiles its types, so later builds run synchronously.
    property var builtSources: ({})

    function markBuilt(source) {
        if (source === "" || builtSources[source])
            return;
        builtSources = Object.assign({}, builtSources, {
            [source]: true
        });
    }

    // Loading by URL parents the object's context to the Loader, so unloading the dash clears its handlers.
    function tabSourceFor(id) {
        const e = entry(id);
        if (!e?.tab)
            return "";
        if (!e.isPlugin)
            return e.tab.source;
        return PluginService.pluginDashComponents[e.pluginId]?.url ?? "";
    }

    function indexId(index) {
        return visibleTabIds[index] ?? defaultTabId;
    }

    function resolveId(tab) {
        if (typeof tab === "number")
            return indexId(tab);
        const raw = String(tab ?? "").trim();
        if (raw === "")
            return defaultTabId;
        if (/^\d+$/.test(raw))
            return indexId(parseInt(raw));
        if (hasTab(raw))
            return raw;
        const lower = raw.toLowerCase();
        return tabIds.find(id => id.toLowerCase() === lower) ?? defaultTabId;
    }

    function indexOf(id) {
        return visibleTabIds.indexOf(id);
    }

    function isCardAvailable(id) {
        const e = entry(id);
        return !!e?.card && e.available !== false;
    }

    function cardSourceFor(id) {
        const e = entry(id);
        if (!e?.card)
            return "";
        if (!e.isPlugin)
            return e.card.source;
        return PluginService.pluginDashCardComponents[e.pluginId]?.url ?? "";
    }

    function clampSize(id, w, h) {
        const card = entry(id)?.card;
        if (!card)
            return {
                "w": w,
                "h": h
            };
        return {
            "w": Math.min(DashMetrics.gridColumns, Math.max(card.minW, Math.min(card.maxW, w))),
            "h": Math.max(card.minH, Math.min(card.maxH, h))
        };
    }

    function minSize(id) {
        const card = entry(id)?.card;
        return {
            "w": card?.minW ?? 1,
            "h": card?.minH ?? 1
        };
    }

    function defaultSize(id) {
        const card = entry(id)?.card;
        return card ? {
            "w": Math.min(DashMetrics.gridColumns, card.w),
            "h": card.h
        } : {
            "w": 1,
            "h": 1
        };
    }
}
