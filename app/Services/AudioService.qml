// Standalone service adapter; UI and helper functions are from upstream Dux Shell.
pragma Singleton
pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Services.Pipewire

Singleton {
    id: root
    readonly property var sink: Pipewire.defaultAudioSink
    readonly property int sinkMaxVolume: 100
    readonly property int wheelVolumeStep: 5
    readonly property string sinkVolumeIconName: volumeIconName(sink)
    readonly property bool sinkSilent: isSilent(sink)
    readonly property var deviceAliases: ({})
    property int refCount: 0

    function addRef() { refCount++ }
    function removeRef() { refCount = Math.max(0, refCount - 1) }

    PwObjectTracker {
        objects: root.refCount > 0 ? Pipewire.nodes.values.filter(node => node.audio && node.isSink && !node.isStream) : []
    }

    function getAvailableSinks() {
        return Pipewire.nodes.values.filter(node => node.audio && node.isSink && !node.isStream);
    }
    function getMaxVolumePercent(node) { return 100; }
    function getNodeVolume(node) { return node?.audio?.volume ?? 0; }
    function setNodeVolume(node, volumeRatio) {
        if (node?.audio) node.audio.volume = Math.max(0, Math.min(1, volumeRatio));
    }
    function setSink(node): bool {
        if (!node) return false;
        Pipewire.preferredDefaultAudioSink = node;
        return true;
    }

    function isSilent(node) {
        const audio = node?.audio;
        if (!audio)
            return false;
        return audio.muted || root.getNodeVolume(node) === 0;
    }

    function volumeIcon(volume, muted) {
        if (muted)
            return "volume_off";
        if (volume === 0)
            return "volume_mute";
        return volume <= 0.33 ? "volume_down" : "volume_up";
    }

    function volumeIconName(node, noDeviceIcon = "volume_off") {
        const audio = node?.audio;
        if (!audio)
            return noDeviceIcon;
        return volumeIcon(root.getNodeVolume(node), audio.muted);
    }

    function sinkIcon(node) {
        if (!node)
            return "speaker";

        const props = node.properties || {};
        const formFactor = (props["device.form-factor"] || "").toLowerCase();

        switch (formFactor) {
        case "headphone":
        case "headset":
        case "hands-free":
        case "handset":
            return "headset";
        case "tv":
        case "monitor":
            return "tv";
        case "speaker":
        case "computer":
        case "hifi":
        case "portable":
        case "car":
            return "speaker";
        }

        const bus = (props["device.bus"] || "").toLowerCase();
        if (bus === "bluetooth")
            return "headset";

        const name = (node.name || "").toLowerCase();
        if (name.includes("hdmi"))
            return "tv";
        if (name.includes("iec958") || name.includes("spdif"))
            return "speaker";

        if (bus === "usb")
            return "headset";

        return "speaker";
    }

    function displayName(node) {
        if (!node) {
            return "";
        }

        if (node.name && deviceAliases[node.name]) {
            return deviceAliases[node.name];
        }

        if (node.properties && node.properties["node.description"]) {
            const desc = node.properties["node.description"];
            if (desc !== node.name) {
                return desc;
            }
        }

        if (node.description && node.description !== node.name) {
            return node.description;
        }

        if (node.properties && node.properties["device.description"]) {
            return node.properties["device.description"];
        }

        if (node.nickname && node.nickname !== node.name) {
            return node.nickname;
        }

        if (node.name.includes("analog-stereo")) {
            return "Built-in Audio Analog Stereo";
        }
        if (node.name.includes("bluez")) {
            return "Bluetooth Audio";
        }
        if (node.name.includes("usb")) {
            return "USB Audio";
        }
        if (node.name.includes("hdmi")) {
            return "HDMI Audio";
        }

        return node.name;
    }
}
