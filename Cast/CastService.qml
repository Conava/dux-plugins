pragma ComponentBehavior: Bound

import QtQuick
import Qt.labs.folderlistmodel
import Quickshell
import Quickshell.Io
import Quickshell.Services.Mpris
import qs.Common
import qs.DCommon.Widgets
import qs.DCommon.FileBrowser
import qs.Modals.FileBrowser
import qs.Modules.ControlCenter.Widgets
import qs.Modules.Plugins
import qs.Modules.Settings.Widgets
import qs.Services
import qs.Widgets as ShellWidgets

// Owns cast-helper and the state every surface binds to. The helper
// runs only while a device list is on screen or a cast is going. Also hosts
// the player window, which needs a single instance.
PluginComponent {
    id: root

    property var popoutService: null

    readonly property string helperName: "cast-helper"
    readonly property string bundledHelper: Paths.strip(Paths.data) + "/cast/bin/" + helperName
    readonly property string devHelper: Paths.strip(Paths.data) + "/cast/dev/" + helperName
    property string helperPath: ""
    property bool helperResolved: false
    // The lowest protocol this plugin works with (cast-helper's protocolVersion).
    readonly property int helperProtocol: 3
    // How the helper names this plugin to other apps using it.
    readonly property string clientId: "dms"
    property bool helperOutdated: false
    property string helperVersion: ""
    // What the last check reported, 0 before the first one.
    property int helperSpeaks: 0
    // Protocol 9 added DLNA and Sonos devices.
    readonly property bool findsRenderers: helperSpeaks >= 9
    // Where their answers to the search come in; the helper has no setting for it.
    readonly property int searchPort: 47831
    readonly property string customHelper: (pluginData.helperPath ?? "").trim().replace(/^~\//, Quickshell.env("HOME") + "/")
    readonly property string installGuide: "https://github.com/Conava/dux-plugins/blob/master/Cast/README.md#1-install-cast-helper"
    // Arch gets the helper from the AUR, which also installs the packages it needs.
    property bool onArch: false
    property string aurHelper: "yay"
    property bool aurFound: false
    // The helper release the download command installs; it has to speak helperProtocol.
    readonly property string helperRelease: "v0.5.0"
    // Downloads that release and installs it only if it matches its SHA256SUMS.
    readonly property string helperDownloadCommand: {
        const base = "https://github.com/Conava/cast-helper/releases/download/" + helperRelease;
        const dir = shellQuote(bundledHelper.substring(0, bundledHelper.lastIndexOf("/")));
        const file = helperName + "-$(uname -m)";
        return "(mkdir -p " + dir + " && cd " + dir + " && dms dl " + base + "/" + file + " --timeout 300 -o " + file
            + " && dms dl " + base + "/SHA256SUMS | grep \" " + file + "$\" | sha256sum -c && chmod +x " + file
            + " && ./" + file + " version && mv " + file + " " + helperName + ")";
    }
    readonly property string helperRepository: "https://github.com/Conava/cast-helper"
    readonly property string dependenciesGuide: "https://github.com/Conava/cast-helper#building-from-source--other-distributions"
    readonly property string firewallGuide: "https://github.com/Conava/dux-plugins/blob/master/Cast/README.md#3-open-the-firewall"

    // How a terminal is told what to run, empty without one. Elevated commands need it.
    property var terminalPrefix: []
    // sudo, the package managers found, the CPU, and immutable where the system can't take packages.
    property var systemTools: []
    readonly property bool canUseSudo: terminalPrefix.length > 0 && systemTools.includes("sudo")
    readonly property bool canInstall: {
        const manager = {
            "arch": "pacman",
            "debian": "apt",
            "fedora": "dnf",
            "opensuse": "zypper"
        }[distro];
        return canUseSudo && systemTools.includes(manager) && !systemTools.includes("immutable");
    }

    // The plugin is written for helperRelease, but works down to helperProtocol.
    readonly property bool helperUpdateAvailable: !!helperPath && !helperOutdated && !!helperVersion && olderVersion(helperVersion, helperRelease)
    // download, aur, or empty where the plugin can't tell how this helper was installed.
    readonly property string helperMethod: {
        const aur = onArch && aurFound && terminalPrefix.length > 0;
        // The architectures the release workflow builds.
        const download = systemTools.includes("glibc") && ["x86_64", "aarch64"].some(cpu => systemTools.includes(cpu)) ? "download" : "";
        if (!helperPath)
            return aur ? "aur" : download;
        if (helperPath === bundledHelper)
            return download;
        return aur && helperPath.startsWith("/usr/") ? "aur" : "";
    }
    readonly property string helperCommand: helperMethod === "aur" ? aurHelper + " -S cast-helper" : helperMethod === "download" ? helperDownloadCommand : ""
    // Shown right above every button that installs or changes something.
    readonly property string helperDisclaimer: {
        if (helperMethod === "download")
            return I18n.trFor("cast", "Downloads cast-helper %1 from github.com/Conava/cast-helper and runs it on this computer. It is not an official part of Dux Shell. The download is verified against the release checksums.").arg(helperRelease);
        if (helperMethod === "aur")
            return I18n.trFor("cast", "Installs cast-helper from the AUR in a terminal. It is not an official part of Dux Shell.");
        return "";
    }
    readonly property string setupDisclaimer: I18n.trFor("cast", "Runs in a terminal. Your password is required.")
    readonly property string firewallDisclaimer: I18n.trFor("cast", "Changes your firewall rules in a terminal. Your password is required.")
    property bool helperUpdating: false
    property bool _swappingHelper: false

    property var devices: []
    // TVs on the network with Cast turned off or missing, so not in devices.
    property var noCast: []
    // The last events with their time, for bug reports; outlives the helper.
    property var history: []
    readonly property bool detailedLogging: pluginData.detailedLogging ?? false
    property var session: null
    property var missing: []
    // The check report: every package, what it's for, and whether it's there.
    property var deps: []
    // What the helper encodes video with, "cpu" without a usable GPU; empty on older helpers.
    property string helperEncoder: ""
    // The GPU package while the CPU encodes and something can be done about that.
    readonly property var cpuHint: helperEncoder !== "cpu" ? null : deps.find(d => d.id === "gst-plugin-va" && (d.driver || d.hint || d.reason === "nvidiaDriver")) ?? null
    property string distro: "arch"
    // Set while a mirror plays on both because sound couldn't be kept off this computer.
    property var soundWarning: null
    property var lastError: null
    property bool checked: false

    property var demand: ({})
    readonly property bool discoveryWanted: Object.keys(demand).length > 0
    property bool starting: false
    property string pendingDevice: ""
    // The TV loads local files from this port, so a firewall rule can allow it.
    readonly property int mediaPort: parseInt(pluginData.mediaPort ?? "47830") || 47830
    readonly property string airplayPorts: pluginData.airplayPorts ?? "47840-47849"

    // firewalld, ufw, other or none; empty until the check ran.
    property string firewall: ""
    property string firewallZone: ""
    // The open ports as {proto, low, high}, or null where the rules can't be read.
    property var firewallRules: null
    property bool firewallMdns: true
    // The local network of the default route, for the ufw command.
    property string lanSubnet: "192.168.0.0/16"
    readonly property var neededPorts: {
        const ports = [{
                "id": "media",
                "proto": "tcp",
                "range": String(mediaPort),
                "label": "TCP " + mediaPort,
                "use": I18n.trFor("cast", "Media playback")
            }];
        if (deps.some(d => d.id === "doubletake" && d.present))
            ports.push({
                "id": "airplay",
                "proto": "udp",
                "range": airplayPorts,
                "label": "UDP " + airplayPorts,
                "use": I18n.trFor("cast", "AirPlay mirroring")
            });
        // Optional: Chromecast and AirPlay work without it, so it never blocks the popout.
        if (findsRenderers)
            ports.push({
                "id": "search",
                "proto": "udp",
                "range": String(searchPort),
                "label": "UDP " + searchPort,
                "use": I18n.trFor("cast", "Finding DLNA and Sonos devices"),
                "optional": true
            });
        return ports;
    }
    // FedoraWorkstation has no mdns service but opens 5353 with its high ports.
    readonly property bool requiredPortsOpen: !!firewallRules && (firewallMdns || portOpen("udp", "5353")) && neededPorts.every(p => p.optional || portOpen(p.proto, p.range))
    readonly property bool firewallOpen: requiredPortsOpen && neededPorts.every(p => portOpen(p.proto, p.range))
    readonly property bool searchPortClosed: findsRenderers && !!firewallRules && !portOpen("udp", String(searchPort))
    readonly property string firewallKey: firewall + " " + neededPorts.filter(p => !p.optional).map(p => p.proto).join(" ")
    // Only where the rules can be read and changed; anyone else manages them by hand.
    readonly property bool canChangeRules: !!firewallRules && canUseSudo && (firewall === "firewalld" || firewall === "ufw")
    // By protocol, what the ports were before being changed here, to offer removing their rules.
    property var previousPorts: ({})
    // Only rules that can be read and say closed count against the setup; saving
    // another port is a deliberate choice, so that counts as fine too.
    readonly property bool firewallReady: firewall !== "" && (!firewallRules || requiredPortsOpen || (pluginData.firewallConfirmed ?? "") === firewallKey)
    readonly property var firewallSteps: firewallStepsFor(neededPorts)
    readonly property string firewallCommand: commandText(firewallSteps)
    readonly property bool helperProblem: helperResolved && (!helperPath || helperOutdated)
    // The popout only points to the settings while this is set.
    readonly property bool setupNeeded: helperProblem || blockingMissing || (checked && firewall !== "" && !firewallReady)
    // Files and links work without what only mirroring needs, such as a video
    // encoder a system may never get, so those packages don't lock the popout.
    readonly property bool blockingMissing: deps.some(d => d.required && !d.present && (d.features ?? []).some(f => f === "discovery" || f === "files"))
    readonly property bool mirroringMissing: !blockingMissing && missing.length > 0
    readonly property bool casting: session !== null
    // The helper is on MPRIS while it casts, also for another app connected to
    // it; the plugin attaches then to show and control that cast.
    readonly property bool helperCasting: Mpris.players.values.some(p => p.dbusName === "org.mpris.MediaPlayer2.cast")
    readonly property bool wanted: discoveryWanted || casting || starting || helperCasting

    readonly property string favorite: pluginData.favoriteDevice ?? ""
    readonly property var favoriteDevice: devices.find(d => d.id === favorite) ?? null
    readonly property var sessionDevice: session ? (devices.find(d => d.id === session.device) ?? Object.assign(deviceFor(session.device), {
                "name": session.name ?? ""
            })) : null
    // Where "Send to" and the player cast: the running cast, the favorite, or the only device found.
    readonly property var defaultDevice: sessionDevice ?? favoriteDevice ?? (devices.length === 1 ? devices[0] : null)
    // AirPlay-only devices can't take files, links and shows.
    readonly property var mediaDevices: devices.filter(d => canMedia(d))
    readonly property var defaultMediaDevice: {
        const chosen = [sessionDevice, favoriteDevice].find(d => d && canMedia(d));
        if (chosen)
            return chosen;
        if (mediaDevices.length === 1)
            return mediaDevices[0];
        // Speakers showing up next to the only Chromecast don't change the target.
        const casts = mediaDevices.filter(d => protocolsOf(d).includes("chromecast"));
        return casts.length === 1 ? casts[0] : null;
    }

    // Seconds per photo; 0 is manual, where photos change only on next and previous.
    readonly property int slideshowInterval: {
        const v = parseInt(pluginData.slideshowInterval ?? "8");
        return isNaN(v) ? 8 : v;
    }

    // The player's folder the running queue came from, "" for anything else.
    property string queueFolder: ""
    property bool queueFromLibrary: false

    // Another app connected to the same helper started the cast.
    readonly property string ownerName: session?.owner && session.owner.id !== clientId ? (session.owner.name || session.owner.id) : ""
    readonly property bool isMedia: session?.kind === "media"
    readonly property var sessionQueue: isMedia ? (session.queue ?? []) : []
    readonly property int sessionIndex: session?.index ?? 0
    readonly property var currentEntry: sessionQueue[sessionIndex] ?? null
    readonly property var currentItem: entryItem(currentEntry)
    readonly property string currentArtist: currentEntry?.artist ?? ""
    readonly property bool isLink: !!currentItem?.url
    readonly property string currentKind: currentEntry?.kind ?? (isLink ? "video" : "")
    readonly property string currentTitle: currentEntry?.title || session?.title || baseName(currentItem?.path ?? currentItem?.url ?? "")
    readonly property bool isQueue: sessionQueue.length > 1
    readonly property bool preparing: isMedia && (session.phase === "converting" || session.phase === "preparing" || currentEntry?.status === "preparing")
    readonly property real prepProgress: session?.progress ?? currentEntry?.progress ?? 0
    readonly property bool slideshowRunning: isMedia && currentKind === "image" && (session.interval ?? 0) > 0
    // A timed slideshow paused from anywhere (here, the island, the pill), as
    // opposed to one in manual mode; the helper tells the two apart.
    readonly property bool slideshowPaused: session?.paused ?? false
    readonly property bool slideshowManual: isQueue && (session.interval ?? 0) === 0 && !slideshowPaused
    // On a photo in manual mode the main button moves on instead of playing.
    readonly property bool manualPhoto: slideshowManual && currentKind === "image"
    // Devices can report a paused linked photo as playing. Others go by the
    // device, as its own remote can pause and resume them.
    readonly property bool linkPaused: currentKind === "link" && slideshowPaused && !hasTimeline && !(session.position > 0)
    readonly property bool mediaPlaying: currentKind === "image" ? slideshowRunning : isMedia && session.playerState === "PLAYING" && !linkPaused
    // Started but not playing yet: the device app launching, or the item loading.
    readonly property bool mediaLoading: starting || isMedia && (session.phase === "starting" || session.phase === "authorizing" || currentKind !== "image" && !["PLAYING", "PAUSED"].includes(session.playerState ?? ""))
    readonly property bool hasTimeline: isMedia && currentKind !== "image" && (session.duration ?? 0) > 0
    // When the current queue item came up, for the slideshow countdown.
    property double indexSince: 0

    // The player's show: an ordered list of files from anywhere. Items are
    // {path, name, kind, missing}; missing marks a file that was moved or deleted.
    property bool playerOpen: false
    property var library: blankShow()
    property int librarySelect: -1
    property string playerDeviceId: ""
    readonly property var playerDevice: mediaDevices.find(d => d.id === playerDeviceId) ?? defaultMediaDevice
    // Id of the show the running queue came from.
    property string playingShowId: ""
    // The player shows the running show.
    readonly property bool showingLibrary: queueFromLibrary && isMedia && library.id === playingShowId
    // Another show is running while the player shows this one.
    readonly property bool otherShowPlaying: queueFromLibrary && isMedia && library.id !== playingShowId
    readonly property var playingShow: queueFromLibrary ? (recentShows.find(r => r.id === playingShowId) ?? null) : null
    // Queue index per path of the running show; the show can be edited while it runs.
    readonly property var queueIndexOf: {
        const map = {};
        if (showingLibrary)
            sessionQueue.forEach((entry, i) => {
                if (!(entry.source in map))
                    map[entry.source] = i;
            });
        return map;
    }
    // What the player's show picker offers: the playing show, the open one, then the recent ones.
    readonly property var showChoices: {
        const list = [];
        const add = entry => {
            if (entry && !list.some(e => e.id === entry.id))
                list.push(entry);
        };
        if (queueFromLibrary && isMedia)
            add(library.id === playingShowId ? showEntry(library, sessionIndex) : playingShow);
        if (library.items.length > 0 || library.draft)
            add(showEntry(library, librarySelect));
        recentShows.forEach(add);
        return list;
    }
    // Shows opened or played lately, saved or not, newest first:
    // {id, title, folder, saved, paths, index}.
    property var recentShows: []
    // Saved shows: name → list of paths.
    property var savedShows: ({})
    // Every device seen so far, id → {name, model}, so settings can offer one
    // that is switched off right now.
    property var knownDevices: ({})

    function rememberDevices(list) {
        let next = null;
        for (const d of list) {
            const known = knownDevices[d.id];
            // A TV with AirPlay and DLNA can show up with one of them only, so they add up.
            const protocols = (known?.protocols ?? []).slice();
            for (const protocol of protocolsOf(d)) {
                if (!protocols.includes(protocol))
                    protocols.push(protocol);
            }
            if (known && known.name === d.name && protocols.length === known.protocols?.length)
                continue;
            next = next ?? Object.assign({}, knownDevices);
            next[d.id] = {
                "name": d.name,
                "model": d.model ?? "",
                "protocols": protocols
            };
        }
        if (!next)
            return;
        knownDevices = next;
        pluginService?.savePluginState(pluginId, "knownDevices", next);
    }

    property var thumbs: ({})
    property var _thumbPending: ({})
    property var _queue: []
    property string _folderSelect: ""
    property string _folderPath: ""
    property bool _folderAppend: false
    // Playlist files waiting for their entries: show index to insert at, or the one playing.
    property var _playlistAt: ({})
    // {device, sources}: where to move a swapped-in show once the device plays it.
    property var _moveAfterEdit: null

    readonly property var imageExtensions: ["jpg", "jpeg", "png", "webp", "gif", "bmp"]
    readonly property var videoExtensions: ["mp4", "mkv", "webm", "m4v", "mov", "avi"]
    readonly property var audioExtensions: ["mp3", "m4a", "flac", "ogg", "opus", "wav", "aac"]
    readonly property var playlistExtensions: ["m3u", "m3u8", "pls"]
    // What the file pickers offer: every kind the player plays, plus playlist files.
    readonly property var pickerFilters: imageExtensions.concat(videoExtensions, audioExtensions, playlistExtensions).map(e => "*." + e)

    function setDemand(key, on) {
        if (!!demand[key] === on)
            return;
        const next = Object.assign({}, demand);
        if (on)
            next[key] = true;
        else
            delete next[key];
        demand = next;
    }

    function baseName(path) {
        return String(path).replace(/\/+$/, "").split("/").pop();
    }

    function kindOf(path) {
        const ext = String(path).split(".").pop().toLowerCase();
        if (imageExtensions.includes(ext))
            return "image";
        if (videoExtensions.includes(ext))
            return "video";
        if (audioExtensions.includes(ext))
            return "audio";
        return "";
    }

    function isPlaylist(path) {
        return playlistExtensions.includes(String(path).split(".").pop().toLowerCase());
    }

    function isUrl(path) {
        return /^[a-z][a-z0-9+.-]*:\/\//i.test(String(path));
    }

    // A queue or show item's identity: its path, or its link.
    function itemKey(item) {
        return item?.path ?? item?.url ?? "";
    }

    // A session queue entry as {path} or {url}, from the source the helper reports.
    function entryItem(entry) {
        const source = entry?.source ?? "";
        if (!source)
            return null;
        return isUrl(source) ? {
            "url": source
        } : {
            "path": source
        };
    }

    function fileUrl(path) {
        return path ? "file://" + path.split("/").map(encodeURIComponent).join("/") : "";
    }

    function protocolsOf(device) {
        return device?.protocols ?? [device?.protocol ?? "chromecast"];
    }

    // Dropdowns pick by label, so a second device with the same name gets a number.
    function deviceLabels(list) {
        const seen = {};
        return list.map(d => {
            seen[d.name] = (seen[d.name] ?? 0) + 1;
            return seen[d.name] > 1 ? d.name + " (" + seen[d.name] + ")" : d.name;
        });
    }

    // The listed device, else what is remembered of it, such as while the helper is off.
    function deviceFor(deviceId) {
        return devices.find(d => d.id === deviceId) ?? Object.assign({
            "id": deviceId
        }, knownDevices[deviceId]);
    }

    function canMedia(device) {
        return protocolsOf(device).some(p => ["chromecast", "dlna", "sonos"].includes(p));
    }

    function canMirror(device) {
        return protocolsOf(device).some(p => ["chromecast", "airplay"].includes(p));
    }

    // Whether the running cast can move to the device.
    function takesCast(device) {
        if (session?.kind === "mirror")
            return canMirror(device) && !/speaker/.test(deviceIcon(device));
        if (!canMedia(device))
            return false;
        const protocols = protocolsOf(device);
        if (protocols.includes("chromecast") || sessionQueue.length === 0)
            return true;
        // DLNA and Sonos have no YouTube app, and Sonos plays sound only. A link can be either.
        const playable = protocols.includes("sonos") ? ["audio", "link"] : ["audio", "link", "video", "image"];
        return sessionQueue.some(e => playable.includes(e.kind));
    }

    // Both Chromecast and AirPlay: the user picks which one mirrors.
    function hasBothProtocols(device) {
        const protocols = protocolsOf(device);
        return protocols.includes("chromecast") && protocols.includes("airplay");
    }

    // How a device mirrors: its remembered choice where it speaks both, else the one it has.
    // Undefined for a device never seen, which leaves it to the helper.
    function mirrorProtocol(device) {
        const choice = (pluginData.mirrorProtocol ?? {})[device.id];
        if (!device.protocols && !device.protocol)
            return choice;
        if (hasBothProtocols(device))
            return choice ?? "chromecast";
        return protocolsOf(device).includes("airplay") ? "airplay" : "chromecast";
    }

    function setMirrorProtocol(deviceId, protocol) {
        const next = Object.assign({}, pluginData.mirrorProtocol ?? {});
        if (protocol === "airplay")
            next[deviceId] = "airplay";
        else
            delete next[deviceId];
        setSetting("mirrorProtocol", next);
    }

    function deviceIcon(device) {
        if (!device)
            return "cast";
        const protocols = protocolsOf(device);
        const model = device.model ?? "";
        if (protocols.includes("sonos"))
            return device.speakers > 1 ? "speaker_group" : "speaker";
        if (!protocols.includes("chromecast")) {
            if (protocols.includes("airplay"))
                return "airplay";
            // A DLNA device can be a TV or a hi-fi, and only some say which.
            if (/\btv\b|television|bravia/i.test(model + " " + (device.name ?? "")))
                return "tv";
            return /speaker|audio|soundbar/i.test(model) ? "speaker" : "cast";
        }
        if (/group/i.test(model))
            return "speaker_group";
        if (/hub|display/i.test(model))
            return "nest_display";
        if (/audio|speaker|mini/i.test(model))
            return "speaker";
        return "tv";
    }

    function clock(seconds) {
        const s = Math.floor(Math.max(0, seconds));
        const h = Math.floor(s / 3600);
        const mm = String(Math.floor(s % 3600 / 60)).padStart(h > 0 ? 2 : 1, "0");
        const ss = String(s % 60).padStart(2, "0");
        return h > 0 ? `${h}:${mm}:${ss}` : `${mm}:${ss}`;
    }

    // The receiver reports its position only on changes; count on from there.
    function positionAt(now) {
        if (!isMedia)
            return 0;
        const elapsed = session.playerState === "PLAYING" && session.positionAt > 0 ? (now - session.positionAt) / 1000 * (session.rate ?? 1) : 0;
        const pos = (session.position ?? 0) + Math.max(0, elapsed);
        return session.duration > 0 ? Math.min(pos, session.duration) : pos;
    }

    // Seconds until the slideshow moves on, or -1 when it doesn't.
    function countdownAt(now) {
        if (!slideshowRunning)
            return -1;
        return Math.max(0, session.interval - (now - indexSince) / 1000);
    }

    // Resolution and frame rate from the quality preset, or from the custom
    // values. A bitrate of 0 lets the helper pick one.
    // More pixels per second than 1080p at 30 fps outruns some devices; the UI
    // marks it experimental.
    readonly property bool experimentalQuality: {
        const [lines, fps] = quality();
        return (lines === 1080 ? 1920 * 1080 : 1280 * 720) * fps > 1920 * 1080 * 30;
    }

    function quality() {
        switch (pluginData.quality ?? "balanced") {
        case "smooth":
            return [1080, 60, 0];
        case "low":
            return [720, 30, 0];
        case "custom":
            return [parseInt(pluginData.resolution ?? "1080"), parseInt(pluginData.frameRate ?? "30"), (pluginData.bitrate ?? 0) * 1000];
        default:
            return [1080, 30, 0];
        }
    }

    function begin(deviceId) {
        lastError = null;
        starting = true;
        pendingDevice = deviceId;
    }

    // The portal's screen picker can't take input while a popout or the
    // Control Center holds the keyboard, so those close before it can open.
    signal portalMayOpen

    function startCast(deviceId) {
        const [lines, fps, kbps] = quality();
        const device = deviceFor(deviceId);
        if (!canMirror(device))
            return;
        // Starting first keeps the helper wanted while the popout closes.
        begin(deviceId);
        portalMayOpen();
        soundWarning = null;
        queueFolder = "";
        queueFromLibrary = false;
        send({
            "cmd": "start",
            "device": deviceId,
            "audio": pluginData.audioTarget ?? "tv",
            "width": lines === 720 ? 1280 : 1920,
            "height": lines,
            "fps": fps,
            "kbps": kbps,
            "codec": pluginData.codec ?? "auto",
            "delay": pluginData.latency ?? 200,
            "restoreToken": pluginService?.loadPluginState(pluginId, "restoreToken", "") ?? "",
            "protocol": mirrorProtocol(device),
            "airplayPorts": airplayPorts
        });
    }

    // AirPlay asks for a PIN shown on the TV, or a password set on the receiver.
    function pair(code) {
        send({
            "cmd": "pair",
            "pin": code
        });
    }

    function setSetting(key, value) {
        pluginService?.savePluginData(pluginId, key, value);
    }

    // Plays one local file on the TV, which decodes the original itself.
    function playFile(deviceId, path) {
        if (isPlaylist(path)) {
            playPlaylist(deviceId, path);
            return;
        }
        begin(deviceId);
        queueFolder = "";
        queueFromLibrary = false;
        send({
            "cmd": "play",
            "device": deviceId,
            "path": path,
            "port": mediaPort,
            "shrinkPhotos": pluginData.shrinkPhotos ?? false,
            "convertVideos": pluginData.convertVideos ?? true
        });
    }

    // Plays a playlist file as a queue; the helper expands it.
    function playPlaylist(deviceId, path) {
        begin(deviceId);
        queueFolder = "";
        queueFromLibrary = false;
        send({
            "cmd": "queue",
            "device": deviceId,
            "items": [
                {
                    "path": path
                }
            ],
            "index": 0,
            "interval": slideshowInterval,
            "repeat": repeatMode,
            "times": repeatTimes,
            "shrinkPhotos": pluginData.shrinkPhotos ?? false,
            "convertVideos": pluginData.convertVideos ?? true,
            "port": mediaPort
        });
    }

    // Plays a YouTube link in the TV's YouTube app, or a direct media link.
    function playLink(deviceId, link) {
        begin(deviceId);
        queueFolder = "";
        queueFromLibrary = false;
        send({
            "cmd": "play",
            "device": deviceId,
            "url": link,
            "port": mediaPort // for files added to the cast later
        });
    }

    // Starts the show as a queue on the device from a show index, leaving out missing files.
    function playLibrary(deviceId, index) {
        const available = library.items.filter(i => !i.missing);
        if (!deviceId || available.length === 0)
            return;
        const items = available.map(i => i.url ? {
                "url": i.path
            } : {
                "path": i.path
            });
        const start = Math.min(library.items.slice(0, Math.max(0, index)).filter(i => !i.missing).length, items.length - 1);
        // Playback this plugin started is swapped in place: the device keeps its media app open.
        const replace = isMedia && !ownerName;
        if (!replace)
            begin(deviceId);
        queueFolder = library.folder;
        queueFromLibrary = true;
        playingShowId = library.id;
        rememberShow(library, start);
        if (replace) {
            mediaCommand("edit", {
                "items": items,
                "index": start
            });
            // The helper moves what it plays, so the move waits until the edit arrived.
            if (session.device !== deviceId)
                _moveAfterEdit = {
                    "device": deviceId,
                    "sources": JSON.stringify(items.map(i => i.path ?? i.url))
                };
            return;
        }
        send({
            "cmd": "queue",
            "device": deviceId,
            "items": items,
            "index": start,
            "interval": slideshowInterval,
            "repeat": repeatMode,
            "times": repeatTimes,
            "shrinkPhotos": pluginData.shrinkPhotos ?? false,
            "convertVideos": pluginData.convertVideos ?? true,
            "port": mediaPort
        });
    }

    // Shows a show item now: jumps within the running queue, or starts it from there.
    function showNow(index) {
        const queueIndex = queueIndexOf[library.items[index]?.path];
        if (showingLibrary && queueIndex !== undefined) {
            mediaCommand("jump", {
                "index": queueIndex
            });
            return;
        }
        playLibrary(playerDevice?.id ?? "", index);
    }

    // What plays again when it ends: "show", "item" or "" for nothing, and how
    // often, 0 until stopped. Shows from before keep their on or off loop.
    readonly property string repeatMode: pluginData.repeat ?? (pluginData.slideshowLoop ? "show" : "")
    readonly property int repeatTimes: pluginData.repeatTimes ?? 0

    // Applies to playback this plugin started right away.
    function setRepeat(mode, times) {
        setSetting("repeat", mode);
        setSetting("repeatTimes", times);
        if (isMedia && !ownerName)
            mediaCommand("repeat", {
                "repeat": mode,
                "times": times
            });
    }

    // Seconds per photo, or 0 for manual; applies to a running show right away.
    function setSlideshowInterval(seconds) {
        setSetting("slideshowInterval", String(seconds));
        if (showingLibrary)
            mediaCommand("slideshow", {
                "interval": seconds
            });
    }

    function mediaCommand(cmd, extra) {
        send(Object.assign({
            "cmd": cmd
        }, extra ?? {}));
    }

    function togglePlay() {
        if (manualPhoto) {
            mediaCommand("next");
            return;
        }
        // Pausing a timed show keeps its interval; the helper reports it as paused.
        if (currentKind === "image") {
            mediaCommand(slideshowPaused ? "resume" : "pause");
            return;
        }
        mediaCommand(mediaPlaying ? "pause" : "resume");
    }

    function skip(seconds) {
        mediaCommand("seek", {
            "position": Math.max(0, positionAt(Date.now()) + seconds)
        });
    }

    function moveTo(deviceId) {
        if (session?.kind === "mirror") {
            if (!canMirror(deviceFor(deviceId)))
                return;
            portalMayOpen();
        }
        send({
            "cmd": "move",
            "device": deviceId
        });
    }

    function stopCast() {
        starting = false;
        send({
            "cmd": "stop"
        });
    }

    // Toggle used by the Control Center tile and the bar pill: stop a running
    // cast, or start one to the favorite device. Returns false when there is
    // nothing to start, so the caller can show the device list instead.
    function toggleFavorite() {
        if (casting || starting) {
            stopCast();
            return true;
        }
        if (!favorite || !canMirror(deviceFor(favorite)))
            return false;
        startCast(favorite);
        return true;
    }

    // Mute is volume 0; unmuting goes back to the level from before.
    property real _unmutedVolume: 0.3

    function toggleMute() {
        const level = session?.volume ?? 0;
        if (level > 0) {
            _unmutedVolume = level;
            setVolume(0);
            return;
        }
        setVolume(_unmutedVolume);
    }

    function setVolume(level) {
        send({
            "cmd": "volume",
            "level": level
        });
    }

    function setFavorite(device) {
        const unset = favorite === device.id;
        setSetting("favoriteDevice", unset ? "" : device.id);
        setSetting("favoriteName", unset ? "" : device.name);
    }

    // A dismissal lasts while the package is missing or the CPU encodes in its place.
    function forgetInstalled() {
        const dismissed = pluginData.dismissedPackages ?? [];
        const kept = dismissed.filter(id => id === cpuHint?.id || !deps.find(d => d.id === id)?.present);
        if (kept.length !== dismissed.length)
            setSetting("dismissedPackages", kept);
    }

    // Once the rules say open, a closed port later is news again.
    onRequiredPortsOpenChanged: {
        if (requiredPortsOpen && pluginData.firewallConfirmed)
            setSetting("firewallConfirmed", "");
    }

    function note(text) {
        history = history.slice(-99).concat([new Date().toTimeString().slice(0, 8) + " " + text]);
    }

    onDetailedLoggingChanged: {
        if (helper.running)
            send({
                "cmd": "debug",
                "on": detailedLogging
            });
    }

    function recheck() {
        send({
            "cmd": "check"
        });
        checkFirewall();
    }

    // Static, so nothing from outside ends up in the shell; $1 is the network interface.
    readonly property string firewallScript: `
if firewall-cmd --state >/dev/null 2>&1; then
    zone=$(firewall-cmd --get-zone-of-interface="$1" 2>/dev/null) || zone=$(firewall-cmd --get-default-zone)
    echo "firewalld $zone"
    # Reading the ports can ask for a password; pkcheck only tells if it would.
    if pkcheck --action-id org.fedoraproject.FirewallD1.config.info --process $$ >/dev/null 2>&1; then
        echo "ports $(firewall-cmd --zone="$zone" --list-ports)"
        echo "services $(firewall-cmd --zone="$zone" --list-services)"
        [ "$zone" = trusted ] && echo "ports 1-65535/tcp 1-65535/udp"
    fi
elif grep -qs '^ENABLED=yes' /etc/ufw/ufw.conf; then
    echo ufw
    if [ -r /etc/ufw/user.rules ]; then
        echo ports
        grep '^### tuple ### allow' /etc/ufw/user.rules
        grep -qs '^DEFAULT_INPUT_POLICY="ACCEPT"' /etc/default/ufw && echo "ports 1-65535/tcp 1-65535/udp"
    fi
elif systemctl is-active -q nftables iptables; then
    echo other
else
    echo none
fi`

    function checkFirewall() {
        Proc.runCommand("cast.route", ["ip", "-4", "-j", "route", "show"], out => {
            let dev = "";
            try {
                const routes = JSON.parse(out);
                dev = routes.find(r => r.dst === "default")?.dev ?? "";
                const lan = routes.find(r => r.dev === dev && r.scope === "link" && r.dst.includes("/"));
                if (lan)
                    root.lanSubnet = lan.dst;
            } catch (e) {}
            Proc.runCommand("cast.firewall", ["sh", "-c", root.firewallScript, "sh", dev], report => root.readFirewall(report));
        });
    }

    // "80,1000:2000" as ufw writes ports, or "1025-65535" as firewalld does.
    function portRules(proto, ports) {
        return ports.split(",").map(p => {
            const [low, high = low] = p.split(/[-:]/).map(Number);
            return {
                "proto": proto,
                "low": low,
                "high": high
            };
        });
    }

    // Why a port or range can't be used, or empty.
    function portProblem(proto, text) {
        const ports = proto === "udp" ? /^(\d+)(?:-(\d+))?$/.exec(text) : /^(\d+)$/.exec(text);
        const low = Number(ports?.[1]);
        const high = Number(ports?.[2] ?? low);
        if (!ports || low < 1024 || high > 65535 || low > high)
            return proto === "udp" ? I18n.trFor("cast", "Enter a port or range between 1024 and 65535") : I18n.trFor("cast", "Enter a port between 1024 and 65535");
        return "";
    }

    // Reports a problem with the port, or an empty string, after checking nothing else listens on it.
    function checkPort(proto, text, done) {
        const problem = portProblem(proto, text);
        if (problem) {
            done(problem);
            return;
        }
        const wanted = portRules(proto, text)[0];
        Proc.runCommand("", ["ss", proto === "udp" ? "-Hlun" : "-Hltn"], out => {
            const taken = out.trim().split("\n").map(l => Number(/:(\d+)$/.exec(l.trim().split(/\s+/)[3] ?? "")?.[1])).some(p => p >= wanted.low && p <= wanted.high);
            done(taken ? I18n.trFor("cast", "This port is already in use") : "");
        });
    }

    function portSaved(proto, oldRange, newRange) {
        const next = Object.assign({}, previousPorts);
        // Going through several ports, the rule to remove is still the first one.
        if (!next[proto] || portRule(proto, oldRange))
            next[proto] = oldRange;
        if (next[proto] === newRange)
            delete next[proto];
        previousPorts = next;
        if (requiredPortsOpen)
            confirmFirewall();
    }

    // A rule for exactly these ports, which can be removed again.
    function portRule(proto, range) {
        const wanted = portRules(proto, range)[0];
        // The search port's rule stays, even after another port had the same number.
        if (findsRenderers && proto === "udp" && range === String(searchPort))
            return null;
        return (firewallRules ?? []).find(r => r.proto === proto && r.low === wanted.low && r.high === wanted.high && (firewall === "firewalld" || r.source)) ?? null;
    }

    function firewallAddSteps(ports) {
        if (firewall === "ufw")
            return ports.map(p => ["sudo", "ufw", "allow", "from", lanSubnet, "to", "any", "port", p.range.replace("-", ":"), "proto", p.proto]);
        const add = ["sudo", "firewall-cmd", "--permanent"].concat(firewallZone ? ["--zone=" + firewallZone] : []);
        return [add.concat(ports.map(p => "--add-port=" + p.range + "/" + p.proto)), ["sudo", "firewall-cmd", "--reload"]];
    }

    function openPort(proto, range) {
        runInTerminal(commandText(firewallAddSteps([{
                "proto": proto,
                "range": range
            }])), checkFirewall);
    }

    function removePortRule(proto, range) {
        const rule = portRule(proto, range);
        if (!rule)
            return;
        const ports = range.replace("-", ":");
        const everywhere = ["0.0.0.0/0", "::/0"].includes(rule.source);
        const steps = firewall === "ufw" ? [["sudo", "ufw", "delete", "allow"].concat(everywhere ? [ports + "/" + proto] : ["from", rule.source, "to", "any", "port", ports, "proto", proto])] : [["sudo", "firewall-cmd", "--permanent"].concat(firewallZone ? ["--zone=" + firewallZone] : [], ["--remove-port=" + range + "/" + proto]), ["sudo", "firewall-cmd", "--reload"]];
        runInTerminal(commandText(steps), checkFirewall);
    }

    function portOpen(proto, range) {
        const wanted = portRules(proto, range)[0];
        return (firewallRules ?? []).some(r => (r.proto === proto || r.proto === "any") && r.low <= wanted.low && r.high >= wanted.high);
    }

    function readFirewall(report) {
        const [head, ...lines] = report.trim().split("\n");
        const [kind, zone] = head.split(" ");
        let rules = null;
        let mdns = kind !== "firewalld";
        for (const line of lines) {
            const words = line.trim().split(/\s+/);
            if (words[0] === "ports") {
                rules = (rules ?? []).concat(...words.slice(1).map(w => portRules(w.split("/")[1], w.split("/")[0])));
            } else if (words[0] === "services") {
                mdns = words.includes("mdns");
            } else if (words[0] === "###") {
                // ### tuple ### allow <proto> <port> <dst> <sport> <src> <direction>
                // Only a plain rule can be named again to delete it.
                const plain = !words[5].includes(",") && words[9] === "in";
                rules = (rules ?? []).concat(portRules(words[4], words[5]).map(r => Object.assign(r, {
                    "source": plain ? words[8] : ""
                })));
            }
        }
        firewall = kind || "none";
        firewallZone = zone ?? "";
        firewallMdns = mdns;
        firewallRules = rules;
    }

    // Writes a bug report to $1, starting with the plugin's part in $2. Static like firewallScript.
    readonly property string reportScript: `
cache="\${XDG_CACHE_HOME:-$HOME/.cache}/dms/cast"
mkdir -p "\${1%/*}"
{
    printf '%s\n' "$2"
    . /etc/os-release
    echo "## System"
    echo "OS: $PRETTY_NAME"
    echo "Kernel: $(uname -r)"
    echo "Session: $XDG_CURRENT_DESKTOP $XDG_SESSION_TYPE"
    echo "Shell: $(dms version | head -n 1)"
    echo "Load: $(cut -d' ' -f1-3 /proc/loadavg)"
    grep -E '^Mem(Total|Available)' /proc/meminfo
    echo "PipeWire: $(pipewire --version | tail -n 1)"
    echo "Portal: $(systemctl --user is-active xdg-desktop-portal)"
    ls /usr/share/xdg-desktop-portal/portals
    echo "avahi-daemon: $(systemctl is-active avahi-daemon)"
    echo
    echo "## GPU"
    lspci -k | grep -iA3 -E 'vga|3d controller|display controller' | cut -c1-120
    echo "Render node vendors:"
    grep -H . /sys/class/drm/renderD*/device/vendor
    gst-inspect-1.0 va | grep -i enc
    gst-inspect-1.0 nvcodec | grep enc
    cat /proc/driver/nvidia/version
    PATH="$PATH:/usr/sbin:/sbin" ldconfig -p | grep -E 'libcuda.so|libnvidia-encode'
    echo "LIBVA_DRIVERS_PATH: $LIBVA_DRIVERS_PATH"
    echo "VA drivers:"
    (IFS=:; for d in \${LIBVA_DRIVERS_PATH:-/usr/lib/dri:/usr/lib64/dri:/usr/lib/x86_64-linux-gnu/dri:/run/opengl-driver/lib/dri}; do realpath -e -- "$d"; done) 2>/dev/null | sort -u | while read -r d; do ls "$d"/*_drv_video.so; done 2>/dev/null
    journalctl -k -p err --since -1d --no-pager | grep -iE 'gpu|drm|i915|xe |nouveau|nvidia' | tail -n 20
    echo
    echo "## Network"
    ip -br -4 addr
    ip -4 route show default
    echo "Wi-Fi: $(nmcli -t -f IN-USE,CHAN,RATE,SIGNAL dev wifi | grep '^\*')"
    echo
    echo "## mDNS"
    for type in _googlecast._tcp _airplay._tcp _androidtvremote2._tcp; do
        echo "$type:"
        timeout 3 avahi-browse -pt "$type"
    done
    echo
    echo "## Crashes"
    coredumpctl --no-pager --since=-1d list cast-helper | tail -n 5
    coredumpctl --no-pager --since=-1d list quickshell | tail -n 5
    echo
    echo "## Helper log"
    tail -n 500 "$cache/serve.log"
    echo
    echo "## Previous helper log"
    tail -n 500 "$cache/serve.old.log"
    echo
    echo "## Shell log"
    journalctl --user -u dms --since -2h --no-pager | grep -i cast | tail -n 300
} 2>&1 | cut -c1-400 | sed "s#$HOME#~#g" > "$1"`

    readonly property string reportFile: Paths.strip(Paths.data) + "/cast/report.txt"

    // Where the widget sits on each bar, for problems only some layouts have.
    function widgetPlacement() {
        const isCast = e => /^(plugin_)?cast(:|$)/.test(typeof e === "string" ? e : e?.id ?? "");
        const bars = (SettingsData.barConfigs ?? []).map(bar => {
            const side = ["left", "center", "right"].find(s => (bar[s + "Widgets"] ?? []).some(isCast));
            const entry = side ? bar[side + "Widgets"].find(isCast) : null;
            return "Bar " + (bar.name ?? bar.id) + ": position " + bar.position + ", enabled " + bar.enabled + ", " + (side ? side + " " + JSON.stringify(entry) : "no Cast");
        });
        return bars.concat(["Control Center: " + (SettingsData.controlCenterWidgets ?? []).some(isCast)]);
    }

    function reportDependency(d) {
        const notes = [d.required ? "required" : "", d.installed ? "installed" : "", d.reason ?? "", d.driver ? "driver " + d.driver : ""].filter(n => n);
        return d.package + (notes.length > 0 ? " (" + notes.join(", ") + ")" : "");
    }

    // What the plugin knows; the rest comes from reportScript.
    function reportState() {
        return ["# Cast report", "",
            "Plugin: " + (pluginService?.availablePlugins?.[pluginId]?.version ?? "?"),
            "Load error: " + JSON.stringify(pluginService?.pluginLoadErrors?.[pluginId] ?? null),
            "Helper: " + (helperPath || "not found") + " " + helperVersion + (helperOutdated ? " (outdated)" : ""),
            "Helper running: " + helper.running + ", wanted by: " + (Object.keys(demand).join(", ") || "nothing"),
            "Detailed logging: " + detailedLogging,
            "Distro family: " + distro,
            "Encoder: " + (helperEncoder || "none reported"),
            "Setup needed: " + setupNeeded,
            "Missing packages: " + (deps.filter(d => !d.present).map(d => reportDependency(d)).join(", ") || "none"),
            "Firewall: " + (firewall || "not checked") + (firewallZone ? " (zone " + firewallZone + ")" : ""),
            "Firewall rules: " + (firewallRules ? (firewallOpen ? "readable, ports open" : "readable, ports not open") : "not readable"),
            "Firewall kept by a port change: " + ((pluginData.firewallConfirmed ?? "") === firewallKey),
            "Needed ports: " + neededPorts.map(p => p.label).join(", "),
            "", "## Cast state",
            "Devices: " + JSON.stringify(devices),
            "TVs without Cast: " + (noCast.join("; ") || "none"),
            "Session: " + JSON.stringify(session).slice(0, 4000),
            "Last error: " + JSON.stringify(lastError),
            "Sound warning: " + JSON.stringify(soundWarning),
            "Settings: " + JSON.stringify(pluginData),
            "", "## Recent events"].concat(history, ["", "## Appearance",
            "Theme: " + Theme.currentTheme + (SessionData.isLightMode ? ", light" : ", dark"),
            "Font scale: " + Theme.fontScale,
            "Language: " + I18n.locale().name,
            "Screens: " + Quickshell.screens.map(s => s.name + " " + s.width + "x" + s.height + " @" + s.devicePixelRatio).join(", ")],
            widgetPlacement(), [""]).join("\n");
    }

    function buildReport(done) {
        Proc.runCommand("", ["sh", "-c", reportScript, "sh", reportFile, reportState()], (out, code) => {
            if (code === 0)
                done();
            else
                ToastService.showError(I18n.trFor("cast", "Failed to create the report"));
        }, 0, 30000);
    }

    function copyReport() {
        buildReport(() => {
            Proc.runCommand("", ["sh", "-c", 'dms cl copy < "$1"', "sh", reportFile], (out, code) => {
                if (code === 0)
                    ToastService.showInfo(I18n.trFor("cast", "Report copied"));
                else
                    ToastService.showError(I18n.trFor("cast", "Failed to copy the report"));
            });
        });
    }

    function openReport() {
        buildReport(() => Qt.openUrlExternally(fileUrl(reportFile)));
    }

    function confirmFirewall() {
        pluginService?.savePluginData(pluginId, "firewallConfirmed", firewallKey);
    }

    function requestThumbnail(path) {
        if (!path || path in thumbs || _thumbPending[path])
            return;
        _thumbPending[path] = true;
        send({
            "cmd": "thumbnail",
            "path": path,
            "size": 256
        });
    }

    // Opens the player. With a path, starts a show from that file's folder with it selected.
    function openPlayer(path) {
        playerOpen = true;
        if (path)
            loadFolder(path.substring(0, path.lastIndexOf("/")), path, false);
    }

    function closePlayer() {
        rememberShow(library, library.id === playingShowId ? sessionIndex : librarySelect);
        playerOpen = false;
    }

    // A show item; links (from playlists) keep their address in path.
    function makeItem(path, title) {
        const url = isUrl(path);
        return {
            "path": path,
            "url": url,
            "name": title || (url ? path : baseName(path)),
            "kind": kindOf(path) || (url ? "audio" : ""),
            "missing": false
        };
    }

    function setItems(items) {
        library = Object.assign({}, library, {
            "items": items
        });
    }

    // draft marks a show the user started, which is kept even while it's empty.
    function blankShow() {
        return {
            "id": String(Date.now()) + Math.random().toString(36).slice(2, 6),
            "title": "",
            "folder": "",
            "saved": "",
            "draft": false,
            "items": []
        };
    }

    // Replaces the player's show, keeping the one it had in the recent shows.
    function switchShow(next, select) {
        rememberShow(library, library.id === playingShowId ? sessionIndex : librarySelect);
        library = next;
        librarySelect = select;
    }

    function newShow() {
        switchShow(Object.assign(blankShow(), {
            "draft": true
        }), -1);
    }

    // Fills the show from a folder, or adds the folder's files to it.
    function loadFolder(folder, selectPath, append) {
        _folderSelect = selectPath ?? "";
        _folderPath = folder;
        _folderAppend = !!append;
        folderModel.folder = fileUrl(folder);
    }

    function collectFolder() {
        const folder = _folderPath;
        const paths = [];
        for (let i = 0; i < folderModel.count; i++) {
            const path = folderModel.get(i, "filePath");
            if (kindOf(path))
                paths.push(path);
        }
        folderModel.folder = "";
        if (_folderAppend && library.items.length > 0) {
            addFiles(paths);
            return;
        }
        const items = paths.map(p => makeItem(p));
        const kept = items.map(i => i.path);
        // The running show's folder opens as that show.
        const playing = queueFromLibrary && isMedia && queueFolder === folder;
        switchShow(Object.assign(blankShow(), {
            "title": baseName(folder),
            "folder": folder,
            "items": items
        }, playing ? {
            "id": playingShowId
        } : {}), Math.max(0, kept.indexOf(playing ? (currentItem?.path ?? "") : _folderSelect)));
    }

    // Adds files at the end; playlist files are expanded by the helper and their
    // entries inserted where the playlist was added.
    function addFiles(paths) {
        const known = new Set(library.items.map(i => i.path));
        let added = [];
        for (const p of paths) {
            if (isPlaylist(p)) {
                _playlistAt[p] = library.items.length + added.length;
                send({
                    "cmd": "playlist",
                    "path": p
                });
            } else if (kindOf(p) && !known.has(p)) {
                added.push(makeItem(p));
            }
        }
        if (added.length === 0)
            return;
        const first = library.items.length === 0;
        library = Object.assign({}, library, {
            "title": first ? "" : library.title,
            "folder": first ? "" : library.folder,
            "items": library.items.concat(added)
        });
        if (first)
            librarySelect = 0;
    }

    function removeItem(index) {
        const items = library.items.slice();
        items.splice(index, 1);
        setItems(items);
        librarySelect = Math.min(librarySelect, items.length - 1);
    }

    // Moves an item; the selection stays on the same item.
    function moveItem(from, to) {
        const items = library.items.slice();
        to = Math.max(0, Math.min(to, items.length - 1));
        if (from === to || from < 0 || from >= items.length)
            return;
        const selectedPath = items[librarySelect]?.path;
        const [item] = items.splice(from, 1);
        items.splice(to, 0, item);
        setItems(items);
        librarySelect = items.findIndex(i => i.path === selectedPath);
    }

    function saveShow(name) {
        name = name.trim();
        if (!name || library.items.length === 0)
            return;
        const next = Object.assign({}, savedShows);
        next[name] = library.items.map(i => i.path);
        savedShows = next;
        pluginService?.savePluginState(pluginId, "shows", savedShows);
        library = Object.assign({}, library, {
            "title": name,
            "saved": name
        });
    }

    // Takes a show off the recent shows; the open one is closed too.
    function forgetShow(id) {
        recentShows = recentShows.filter(r => r.id !== id);
        pluginService?.savePluginState(pluginId, "recentShows", recentShows);
        if (library.id !== id)
            return;
        library = blankShow();
        librarySelect = -1;
    }

    function deleteShow(name) {
        const next = Object.assign({}, savedShows);
        delete next[name];
        savedShows = next;
        pluginService?.savePluginState(pluginId, "shows", savedShows);
    }

    function openShow(name) {
        const paths = savedShows[name] ?? [];
        switchShow(Object.assign(blankShow(), {
            "title": name,
            "saved": name,
            "items": paths.map(p => makeItem(p))
        }), 0);
        markMissing();
    }

    function openRecent(entry) {
        if (!entry || entry.id === library.id)
            return;
        switchShow({
            "id": entry.id,
            "title": entry.title,
            "folder": entry.folder,
            "saved": entry.saved,
            "draft": entry.draft ?? false,
            "items": entry.paths.map(p => makeItem(p))
        }, entry.id === playingShowId ? sessionIndex : entry.index);
        markMissing();
    }

    // A name for a show without one: its first item, and how many follow.
    function showName(title, names) {
        if (title)
            return title;
        if (names.length <= 1)
            return names[0] ?? I18n.trFor("cast", "New show");
        return I18n.trFor("cast", "%1 and %2 more").arg(names[0]).arg(names.length - 1);
    }

    // A playlist's entries came back: play them, or put them into the show.
    function insertPlaylist(path, entries) {
        if (!(path in _playlistAt))
            return;
        const at = Math.min(_playlistAt[path], library.items.length);
        delete _playlistAt[path];
        const items = entries.map(e => makeItem(e.path ?? e.url ?? "", e.title ?? ""));
        const first = library.items.length === 0;
        const next = library.items.slice();
        next.splice(at, 0, ...items);
        library = Object.assign({}, library, {
            "title": first ? baseName(path).replace(/\.[^.]+$/, "") : library.title,
            "folder": first ? "" : library.folder,
            "items": next
        });
        if (first || librarySelect < 0)
            librarySelect = 0;
        markMissing();
    }

    // Marks files of the show that no longer exist, without taking them out.
    function markMissing() {
        const paths = library.items.filter(i => !i.url).map(i => i.path);
        if (paths.length === 0)
            return;
        Proc.runCommand("cast.checkFiles", ["stat", "--printf=%n\\n", "--"].concat(paths), stdout => {
            const found = new Set(stdout.split("\n"));
            root.setItems(root.library.items.map(i => Object.assign({}, i, {
                            "missing": !i.url && !found.has(i.path)
                        })));
        });
    }

    // A show as the recent shows keep it.
    function showEntry(show, index) {
        return {
            "id": show.id,
            "title": show.title,
            "folder": show.folder,
            "saved": show.saved,
            "draft": show.draft ?? false,
            "paths": show.items.map(i => i.path),
            "index": Math.max(0, index ?? 0)
        };
    }

    function rememberShow(show, index) {
        if (!show || show.items.length === 0 && !show.draft)
            return;
        const entry = showEntry(show, index);
        recentShows = [entry].concat(recentShows.filter(r => r.id !== show.id)).slice(0, 8);
        pluginService?.savePluginState(pluginId, "recentShows", recentShows);
    }

    // A show ends with its cast: the player goes back to its start page, which
    // offers to continue it.
    function endShow() {
        if (library.id === playingShowId) {
            rememberShow(library, sessionIndex);
            library = blankShow();
            librarySelect = -1;
        }
        queueFromLibrary = false;
    }

    // Continues a recent show on the device where it stopped.
    function continueShow(entry) {
        openRecent(entry);
        playLibrary(playerDevice?.id ?? "", entry.index);
    }

    // Keeps where the running show is, for going back to it.
    function rememberPlayingIndex(index) {
        const at = recentShows.findIndex(r => r.id === playingShowId);
        if (at < 0)
            return;
        const next = recentShows.slice();
        next[at] = Object.assign({}, next[at], {
            "index": index
        });
        recentShows = next;
        pluginService?.savePluginState(pluginId, "recentShows", recentShows);
    }

    // Plain words for a helper feature id.
    function featureText(feature) {
        switch (feature) {
        case "discovery":
            return I18n.trFor("cast", "Device discovery");
        case "mirroring":
            return I18n.trFor("cast", "Screen mirroring");
        case "sound":
            return I18n.trFor("cast", "Audio streaming");
        case "tvOnlySound":
            return I18n.trFor("cast", "Audio routing");
        case "files":
            return I18n.trFor("cast", "Media playback");
        case "mkv":
            return I18n.trFor("cast", "MKV support");
        case "convert":
            return I18n.trFor("cast", "Format conversion");
        case "photos":
            return I18n.trFor("cast", "Photo compression");
        case "heic":
            return I18n.trFor("cast", "HEIC support");
        case "airplay":
            return I18n.trFor("cast", "AirPlay");
        case "thumbnails":
            return I18n.trFor("cast", "Video thumbnails");
        }
        return feature ?? "";
    }

    function featuresText(features) {
        return (features ?? []).map(f => featureText(f)).join(", ");
    }

    // The check's entries for ids. An error or queue entry's own deps are newer
    // and replace what the check said about installed, reason and driver.
    function dependencyInfo(ids, eventDeps) {
        return (ids ?? []).map(id => {
            const dep = Object.assign({
                "id": id,
                "package": id
            }, deps.find(d => d.id === id));
            if (!eventDeps)
                return dep;
            delete dep.installed;
            delete dep.reason;
            delete dep.driver;
            return Object.assign(dep, eventDeps.find(d => d.id === id));
        });
    }

    // Nothing to install or run; a distro hint can still fix a missing encoder.
    function unfixable(dep) {
        return !!dep.installed && dep.reason !== "intelDriver" && (["nvidiaOnly", "nvidiaDriver", "nvidiaEncoder"].includes(dep.reason) || !dep.hint);
    }

    // One unfixable package keeps the feature off, whatever else gets installed.
    function blocked(ids, eventDeps) {
        return dependencyInfo(ids, eventDeps).some(d => unfixable(d));
    }

    // Why an installed package can't be used, "" where installing its driver says
    // it all. brief leaves out what to do.
    function vaText(dep, brief) {
        switch (dep.reason) {
        case "intelDriver":
            if (dep.driver)
                return "";
            const missing = I18n.trFor("cast", "Intel's video driver is missing");
            return brief || dep.hint ? missing : missing + "\n" + I18n.trFor("cast", "Install Intel's VA-API driver");
        case "nvidiaOnly":
            return I18n.trFor("cast", "Update cast-helper to use the NVIDIA GPU");
        case "nvidiaDriver":
            return I18n.trFor("cast", "NVIDIA's driver with NVENC is missing");
        case "nvidiaEncoder":
            return I18n.trFor("cast", "The NVIDIA driver offers no video encoder");
        default:
            return brief || dep.hint ? I18n.trFor("cast", "Your GPU driver can't encode H.264 or HEVC") : I18n.trFor("cast", "Your GPU driver can't encode H.264 or HEVC. Check that its VA-API driver is up to date");
        }
    }

    // Why the CPU encodes. Unlike vaText, it names a missing driver that can be installed.
    function cpuReason(dep) {
        return dep.reason ? vaText(Object.assign({}, dep, {
            "driver": ""
        }), true) : "";
    }

    // What to install on this distro for dependency ids; one package can cover
    // several ids, and an installed one only needs its driver, if any.
    function packagesFor(ids, eventDeps) {
        const names = dependencyInfo(ids, eventDeps).map(d => d.installed ? d.driver : d.package).filter(n => n);
        return names.filter((n, i) => names.indexOf(n) === i);
    }

    // The install command for this distro family, or just the package names on
    // the rest (NixOS, Gentoo, Void, …), whose users know their package manager.
    readonly property bool knownDistro: ["arch", "debian", "fedora", "opensuse"].includes(distro) && !systemTools.includes("immutable")

    function installCommand(ids, eventDeps) {
        const packages = packagesFor((ids ?? []).filter(id => !deps.find(d => d.id === id)?.manual), eventDeps);
        if (packages.length === 0 || blocked(ids, eventDeps))
            return "";
        const install = {
            "arch": ["sudo", "pacman", "-S", "--needed"],
            "fedora": ["sudo", "dnf", "install"],
            "debian": ["sudo", "apt", "install"],
            "opensuse": ["sudo", "zypper", "install"]
        }[distro];
        if (!install || !knownDistro)
            return packages.join(" ");
        const steps = [install.concat(packages)];
        // avahi counts as missing until its daemon runs.
        if (ids.includes("avahi"))
            steps.push(["sudo", "systemctl", "enable", "--now", "avahi-daemon"]);
        return commandText(steps);
    }

    // A package installed by hand has a command only where a hint gives one, as the AUR does.
    function manualCommand(id) {
        const command = hintsFor([id])[0]?.commands[0]?.command ?? "";
        return knownDistro && !/^https?:/.test(command) ? command : "";
    }

    readonly property bool firewallPending: canUseSudo && !firewallOpen && firewallCommand !== ""

    readonly property bool aurSetup: helperProblem && helperMethod === "aur"
    // The helper knows the packages of each distro, so without one yet it installs them itself.
    readonly property bool setupCoversPackages: helperProblem && !!helperCommand && helperCanInstall
    readonly property bool helperCanInstall: canUseSudo && !systemTools.includes("immutable") && ["pacman", "apt", "dnf", "zypper"].some(t => systemTools.includes(t))

    // With AirPlay on its way, the firewall step covers its ports too.
    function setupFirewall(ids, full) {
        const airplay = full && (aurSetup || (ids ?? []).includes("doubletake")) && !neededPorts.some(p => p.id === "airplay");
        return commandText(firewallStepsFor(neededPorts.concat(airplay ? [{
                    "proto": "udp",
                    "range": airplayPorts
                }] : [])));
    }

    // What one click can do: the helper, these packages and the firewall. full adds what's optional.
    function setupParts(ids, full) {
        const manual = (ids ?? []).filter(id => deps.find(d => d.id === id)?.manual);
        const helperParts = [];
        const covered = setupCoversPackages;
        if (helperProblem && helperCommand) {
            helperParts.push(aurSetup ? commandText([[aurHelper, "-S", "--needed", helperName]]) : helperCommand);
            if (helperCanInstall)
                helperParts.push(commandText([[aurSetup ? helperName : bundledHelper, "install-missing", full ? "all" : "required"]]));
        }
        return helperParts.concat(covered ? [] : [knownDistro ? installCommand(ids) : ""].concat(manual.map(manualCommand)), firewallPending ? [setupFirewall(ids, full)] : []).filter(c => c);
    }

    function setupCommand(ids, full) {
        return setupParts(ids, full).join(" && ");
    }

    function setupItems(ids, full) {
        const included = (ids ?? []).filter(id => deps.find(d => d.id === id)?.manual ? manualCommand(id) : knownDistro);
        const missingLabel = full ? I18n.trFor("cast", "All missing packages") : I18n.trFor("cast", "Missing required packages");
        const helper = !helperProblem || !helperCommand ? [] : [helperName].concat(helperCanInstall ? [missingLabel] : []);
        return helper.concat(setupCoversPackages ? [] : packagesFor(included), firewallPending ? [I18n.trFor("cast", "Firewall rules")] : []);
    }

    function runSetup(ids, full) {
        runInTerminal(setupCommand(ids, full), () => {
            root.restartHelper();
            root.checkFirewall();
        });
    }

    function firewallStepsFor(ports) {
        switch (firewall) {
        case "firewalld":
            {
                const add = ["sudo", "firewall-cmd", "--permanent"].concat(firewallZone ? ["--zone=" + firewallZone] : []);
                return [add.concat(["--add-service=mdns"])].concat(firewallAddSteps(ports));
            }
        case "ufw":
            return firewallAddSteps(ports);
        }
        return [];
    }

    // Everything that ends up in a shell goes through here, so ports from the
    // settings or a zone name can't be more than one argument.
    function shellQuote(arg) {
        return /^[\w@%+=:,.\/-]+$/.test(arg) ? arg : "'" + arg.replace(/'/g, "'\\''") + "'";
    }

    function commandText(steps) {
        return steps.map(step => step.map(shellQuote).join(" ")).join(" && ");
    }

    function olderVersion(version, wanted) {
        const parts = v => v.replace(/^v/, "").split(".").map(Number);
        const [a, b] = [parts(version), parts(wanted)];
        for (let i = 0; i < 3; i++) {
            if ((a[i] ?? 0) !== (b[i] ?? 0))
                return (a[i] ?? 0) < (b[i] ?? 0);
        }
        return false;
    }

    // Static like firewallScript; $1 is the terminal set in the shell.
    readonly property string installToolsScript: `
for terminal in "$1" xdg-terminal-exec ghostty kitty foot alacritty wezterm konsole ptyxis gnome-terminal kgx xfce4-terminal terminator xterm; do
    if command -v "$terminal" >/dev/null 2>&1; then
        echo "terminal $terminal"
        break
    fi
done
for tool in sudo pacman apt dnf zypper; do
    command -v "$tool" >/dev/null 2>&1 && echo "$tool"
done
uname -m
# The release builds need a glibc loader, which Alpine and NixOS don't have.
if [ ! -e /etc/NIXOS ] && { [ -e /lib64/ld-linux-x86-64.so.2 ] || [ -e /lib/ld-linux-aarch64.so.1 ]; }; then
    echo glibc
fi
# ostree (Silverblue, Bazzite), transactional-update (MicroOS, Aeon), or a read-only / or /usr (SteamOS).
if [ -e /run/ostree-booted ] || [ -x /usr/sbin/transactional-update ] ||
    awk '$2 == "/" || $2 == "/usr" { split($4, o, ","); ro = o[1] == "ro" } END { exit !ro }' /proc/mounts; then
    echo immutable
fi`

    function checkInstallTools() {
        Proc.runCommand("cast.installTools", ["sh", "-c", installToolsScript, "sh", SessionData.resolveTerminal()], out => {
            const lines = out.trim().split("\n");
            const terminal = (lines.find(l => l.startsWith("terminal ")) ?? "").slice("terminal ".length);
            root.systemTools = lines.filter(l => !l.startsWith("terminal "));
            root.terminalPrefix = root.terminalArgs(terminal);
        });
    }

    function terminalArgs(terminal) {
        switch (terminal.split("/").pop()) {
        case "":
            return [];
        case "xdg-terminal-exec":
        case "kitty":
        case "foot":
            return [terminal];
        case "gnome-terminal":
            return [terminal, "--wait", "--"];
        case "ptyxis":
        case "kgx":
            return [terminal, "--"];
        case "wezterm":
            return [terminal, "start", "--always-new-process", "--"];
        case "xfce4-terminal":
        case "terminator":
            return [terminal, "-x"];
        }
        return [terminal, "-e"];
    }

    // Shows the command and waits for Enter, so a failure can be read. The helper
    // caches what's installed, so by default it restarts to see the new packages.
    function runInTerminal(command, done) {
        const script = 'printf "%s\\n\\n" "$1"; sh -c "$1" && echo "$2" || echo "$3"; echo "$4"; read -r _';
        Proc.runCommand("", terminalPrefix.concat(["sh", "-c", script, "sh", command, I18n.trFor("cast", "Done"), I18n.trFor("cast", "The command failed"), I18n.trFor("cast", "Press Enter to close this window")]), () => (done ?? restartHelper)(), 0, Proc.noTimeout);
    }

    function installHelper() {
        if (helperMethod === "aur") {
            runInTerminal(helperCommand);
            return;
        }
        helperUpdating = true;
        Proc.runCommand("cast.downloadHelper", ["sh", "-c", helperDownloadCommand], (out, code) => {
            root.helperUpdating = false;
            if (code !== 0) {
                ToastService.showError(I18n.trFor("cast", "Failed to download the Cast helper"));
                return;
            }
            ToastService.showInfo(I18n.trFor("cast", "Cast helper installed"));
            root.restartHelper();
        }, 0, Proc.noTimeout);
    }

    // The shared helper stays up while anyone uses it, so a new binary needs it
    // stopped. A running cast is left alone: the next start uses the new one.
    function restartHelper() {
        if (casting || starting || helperCasting) {
            findHelper();
            return;
        }
        _swappingHelper = helper.running;
        Proc.runCommand("cast.stopHelper", ["pkill", "-x", helperName], () => {
            if (!helper.running)
                root.findHelper();
        });
    }

    // A distro step beyond the package: what to do, and commands where there is one.
    function hintInfo(hint) {
        switch (hint) {
        case "rpmfusionVA":
            return {
                "text": I18n.trFor("cast", "Hardware video encoding needs the drivers from RPM Fusion"),
                "commands": [
                    {
                        "label": "AMD",
                        "command": "sudo dnf swap mesa-va-drivers mesa-va-drivers-freeworld"
                    },
                    {
                        "label": "Intel",
                        "command": "sudo dnf swap libva-intel-media-driver intel-media-driver --allowerasing"
                    }
                ]
            };
        case "packmanVA":
            return {
                "text": I18n.trFor("cast", "Hardware video encoding on AMD needs Mesa from Packman"),
                "commands": []
            };
        case "doubletakeAUR":
            return {
                "text": I18n.trFor("cast", "Install doubletake-bin from the AUR"),
                "commands": [
                    {
                        "label": "",
                        "command": root.aurFound ? root.aurHelper + " -S doubletake-bin" : "https://aur.archlinux.org/packages/doubletake-bin"
                    }
                ]
            };
        case "doubletakeRelease":
            return {
                "text": I18n.trFor("cast", "Install doubletake from its releases page"),
                "commands": [
                    {
                        "label": "",
                        "command": "https://github.com/omarroth/doubletake/releases"
                    }
                ]
            };
        case "noPackage":
            return {
                "text": I18n.trFor("cast", "Not available in the repositories of this distribution"),
                "commands": []
            };
        case "rpmfusionHeif":
            return {
                "text": I18n.trFor("cast", "HEIC photos need libheif-freeworld from RPM Fusion"),
                "commands": [
                    {
                        "label": "",
                        "command": "sudo dnf install libheif-freeworld"
                    }
                ]
            };
        }
        return null;
    }

    // The hints of the given dependency ids, each once.
    function hintsFor(ids) {
        const seen = [];
        for (const id of ids ?? []) {
            const hint = deps.find(d => d.id === id)?.hint;
            if (hint && !seen.includes(hint))
                seen.push(hint);
        }
        // A command for a system that can't take packages would only fail.
        return seen.map(h => hintInfo(h)).filter(h => h).map(h => knownDistro ? h : Object.assign({}, h, {
                "commands": h.commands.filter(c => /^https?:/.test(c.command))
            }));
    }

    function missingText(feature) {
        return I18n.trFor("cast", "%1 requires additional packages").arg(featureText(feature));
    }

    function featureTitle(feature, ids, eventDeps) {
        if (packagesFor(ids, eventDeps).length > 0 && !blocked(ids, eventDeps))
            return missingText(feature);
        // AirPlay mirroring doesn't depend on VA-API, so only Chromecast is ruled out.
        if (feature === "mirroring")
            return I18n.trFor("cast", "Mirroring to Chromecast isn't available");
        return I18n.trFor("cast", "%1 isn't available").arg(featureText(feature));
    }

    function reasonLines(ids, eventDeps, brief) {
        return dependencyInfo(ids, eventDeps).filter(d => d.installed).map(d => vaText(d, brief)).filter(t => t);
    }

    // The reasons, then what to install.
    function missingHint(ids, eventDeps) {
        const lines = reasonLines(ids, eventDeps);
        const names = blocked(ids, eventDeps) ? [] : packagesFor(ids, eventDeps);
        if (names.length > 0)
            lines.push(I18n.trFor("cast", "Install %1").arg(names.join(", ")));
        return lines.join("\n");
    }

    // For installed packages the card also says what the distro needs; an
    // AirPlay error below it would not repeat that.
    function cardSubtitle(ids) {
        const installed = dependencyInfo(ids).filter(d => d.installed).map(d => d.id);
        if (installed.length === 0)
            return "";
        return [missingHint(ids)].concat(hintsFor(installed).map(h => h.text)).join("\n");
    }

    // Why a queue item failed, on one line: the reason, or what to install.
    function itemErrorText(entry) {
        if (entry?.error !== "missingDependency" || !entry.feature)
            return errorText(entry?.error ?? "");
        const eventDeps = entry.deps ?? [];
        const reasons = reasonLines(entry.missing, eventDeps, true);
        const detail = reasons.length > 0 ? reasons.join(" · ") : missingHint(entry.missing, eventDeps);
        return [featureTitle(entry.feature, entry.missing, eventDeps), detail].join(" · ");
    }

    // The headline for an error event; a missing package names the feature it's for.
    function errorTitle(err) {
        if (err?.code === "missingDependency" && err.feature)
            return featureTitle(err.feature, err.missing, err.deps ?? []);
        return errorText(err?.code);
    }

    function errorText(code) {
        switch (code) {
        case "missingDependency":
            return I18n.trFor("cast", "Additional packages required");
        case "portalDenied":
            return I18n.trFor("cast", "Screen sharing was cancelled");
        case "deviceLost":
            return I18n.trFor("cast", "Lost the connection to the cast device");
        case "deviceNotFound":
            return I18n.trFor("cast", "The cast device is no longer on the network");
        case "launchRefused":
            return I18n.trFor("cast", "The cast device refused the cast");
        case "authorizationTimeout":
            return I18n.trFor("cast", "The cast wasn't accepted on the device in time");
        case "encoderMissing":
            return I18n.trFor("cast", "No video encoder found for this device");
        case "pipelineFailed":
            return I18n.trFor("cast", "Screen capture stopped unexpectedly");
        case "unsupportedFile":
            return I18n.trFor("cast", "This file can't be played on the cast device");
        case "loadFailed":
            return I18n.trFor("cast", "The cast device couldn't play this file");
        case "receiverStopped":
            return I18n.trFor("cast", "The cast was ended on the device");
        case "serverUnreachable":
            return I18n.trFor("cast", "The cast device can't reach this computer");
        case "convertFailed":
            return I18n.trFor("cast", "Preparing the video for the device failed");
        case "portInUse":
            return I18n.trFor("cast", "The port for playing files is already in use");
        case "airplayFailed":
            return I18n.trFor("cast", "AirPlay connection failed");
        case "airplayNoMedia":
            return findsRenderers ? I18n.trFor("cast", "This device can't play files and links") : I18n.trFor("cast", "Files and links play over Chromecast only");
        case "youtubeFailed":
            return I18n.trFor("cast", "YouTube didn't start on the cast device");
        case "unsupportedLink":
            // From protocol 9 also a stream, a playlist or a YouTube link the device can't play.
            return findsRenderers ? I18n.trFor("cast", "This link can't be played on the cast device") : I18n.trFor("cast", "Only http and https links can be played");
        case "youtubeInQueue":
            return findsRenderers ? I18n.trFor("cast", "This link can't be played on the cast device") : I18n.trFor("cast", "Casting failed");
        case "busy":
            return ownerName ? I18n.trFor("cast", "%1 is already casting").arg(ownerName) : I18n.trFor("cast", "Already casting");
        case "helperCrashed":
            return I18n.trFor("cast", "The cast helper stopped unexpectedly");
        case "avahi":
            return I18n.trFor("cast", "Device discovery is unavailable");
        default:
            return I18n.trFor("cast", "Casting failed");
        }
    }

    // A second line under the error: what to do about it, where there is something.
    function errorHint(err) {
        switch (err?.code) {
        case "missingDependency":
            return missingHint(err.missing, err.deps ?? []);
        case "serverUnreachable":
            return I18n.trFor("cast", "Allow TCP port %1 in your firewall").arg(mediaPort);
        case "portInUse":
            return I18n.trFor("cast", "Pick another port in the settings");
        case "pipelineFailed":
            // Only set for a PipeWire older than 1.6.
            return err.pipewire ? I18n.trFor("cast", "PipeWire %1 can cause this. Upgrade to 1.6 or newer for full support.").arg(err.pipewire) : "";
        default:
            // The helper's own detail is English and stays in the log.
            return "";
        }
    }

    function send(msg) {
        // Only the command, what it plays stays out of the timeline.
        if (!["check", "discover", "thumbnail", "volume", "debug"].includes(msg.cmd))
            note("sent " + msg.cmd);
        _queue.push(JSON.stringify(msg) + "\n");
        if (helper.running)
            flush();
        else
            ensureRunning();
    }

    function flush() {
        const lines = _queue;
        _queue = [];
        for (const line of lines)
            helper.write(line);
    }

    function ensureRunning() {
        if (helper.running)
            return;
        if (!helperResolved)
            return;
        if (!helperPath || helperOutdated) {
            // The setup view takes over; nothing queued should run once the helper is installed.
            _queue = [];
            starting = false;
            return;
        }
        helper.stdinEnabled = true;
        helper.running = true;
    }

    // Edits to the running show go to the device, which keeps playing the
    // current item when it's still in the show.
    function syncShow() {
        if (!showingLibrary)
            return;
        const sources = library.items.filter(i => !i.missing).map(i => i.path);
        if (JSON.stringify(sources) === JSON.stringify(sessionQueue.map(e => e.source)))
            return;
        if (sources.length === 0) {
            stopCast();
            return;
        }
        const at = sources.indexOf(currentEntry?.source);
        mediaCommand("edit", {
            "items": sources.map(s => isUrl(s) ? {
                    "url": s
                } : {
                    "path": s
                }),
            "index": at >= 0 ? at : Math.min(sessionIndex, sources.length - 1)
        });
    }

    onLibraryChanged: syncShow()

    function handle(line) {
        let msg;
        try {
            msg = JSON.parse(line);
        } catch (e) {
            console.warn("cast: bad helper output:", line);
            return;
        }
        switch (msg.event) {
        case "state":
            {
                const next = msg.session ?? null;
                // An edit can move the current item without the device showing another one.
                const source = next?.queue?.[next.index ?? 0]?.source ?? "";
                const moved = source !== (currentEntry?.source ?? "");
                if (!next || moved || next.device !== session?.device || next.interval !== session?.interval)
                    indexSince = Date.now();
                if (next && session && next.index !== session.index && queueFromLibrary)
                    rememberPlayingIndex(next.index ?? 0);
                // The player's selection follows what the device shows.
                if (next && moved && queueFromLibrary && library.id === playingShowId) {
                    const at = library.items.findIndex(i => i.path === source);
                    if (at >= 0)
                        librarySelect = at;
                }
                if (!next && session && queueFromLibrary && !starting)
                    endShow();
                // Edits made while the show was starting.
                if (next && !session && queueFromLibrary)
                    Qt.callLater(syncShow);
                // Another app's queue isn't one of the player's shows.
                if (next?.owner && next.owner.id !== clientId) {
                    queueFolder = "";
                    queueFromLibrary = false;
                }
                if ((next?.phase ?? "") !== (session?.phase ?? "")) {
                    // The first state of a start carries only device and phase.
                    const where = next ? (next.name ?? (msg.devices ?? devices).find(d => d.id === next.device)?.name ?? next.device) : "";
                    note(next ? [next.kind, next.phase, "on " + where].filter(Boolean).join(" ") : "cast ended");
                }
                devices = msg.devices ?? [];
                noCast = msg.noCast ?? [];
                rememberDevices(devices);
                session = next;
                if (_moveAfterEdit && (!next || JSON.stringify((next.queue ?? []).map(e => e.source)) === _moveAfterEdit.sources)) {
                    const target = _moveAfterEdit.device;
                    _moveAfterEdit = null;
                    if (next)
                        moveTo(target);
                }
                if (!next)
                    soundWarning = null;
                if (session)
                    starting = false;
                return;
            }
        case "error":
            starting = false;
            lastError = msg;
            note("error " + msg.code + " " + (msg.detail ?? ""));
            console.warn("cast:", msg.code, msg.detail ?? "");
            // The device couldn't reach the port after all, so the setup comes back.
            if (msg.code === "serverUnreachable")
                pluginService?.savePluginData(pluginId, "firewallConfirmed", "");
            return;
        case "check":
            // An outdated helper still reports what's installed.
            missing = msg.missing ?? [];
            deps = msg.deps ?? [];
            helperEncoder = msg.encoder ?? "";
            distro = msg.distro ?? "arch";
            forgetInstalled();
            // Helpers up to 0.0.2 don't report it and speak protocol 1.
            if ((msg.protocol ?? 1) < helperProtocol) {
                console.warn("cast: helper speaks protocol", msg.protocol, "but the plugin needs", helperProtocol);
                helperOutdated = true;
                starting = false;
                _queue = [];
                helper.stdinEnabled = false;
                return;
            }
            helperSpeaks = msg.protocol ?? 1;
            helperVersion = msg.version ?? "";
            checked = true;
            return;
        case "warning":
            note("warning " + msg.code);
            if (msg.code === "soundOnBoth" || msg.code === "airplaySound")
                soundWarning = msg;
            return;
        case "restoreToken":
            pluginService?.savePluginState(pluginId, "restoreToken", msg.token ?? "");
            return;
        case "playlist":
            insertPlaylist(msg.path, msg.items ?? []);
            return;
        case "thumbnail":
            {
                const next = Object.assign({}, thumbs);
                next[msg.path] = fileUrl(String(msg.file ?? "").replace(/^~\//, Quickshell.env("HOME") + "/"));
                thumbs = next;
                delete _thumbPending[msg.path];
                return;
            }
        }
    }

    onDiscoveryWantedChanged: {
        if (discoveryWanted || helper.running)
            send({
                "cmd": "discover",
                "on": discoveryWanted
            });
    }

    onWantedChanged: {
        if (wanted) {
            idleStop.stop();
            ensureRunning();
            return;
        }
        idleStop.restart();
    }

    // Stops the helper a moment after nothing needs it, so a panel closing
    // just as a cast starts can't cut the helper off mid-command. Closing
    // stdin lets it clean up and exit by itself.
    Timer {
        id: idleStop
        interval: 2000
        onTriggered: {
            if (!root.wanted && helper.running)
                helper.stdinEnabled = false;
        }
    }

    onPlayerOpenChanged: setDemand("player", playerOpen)

    Component.onCompleted: {
        recentShows = pluginService?.loadPluginState(pluginId, "recentShows", []) ?? [];
        savedShows = pluginService?.loadPluginState(pluginId, "shows", {}) ?? {};
        knownDevices = pluginService?.loadPluginState(pluginId, "knownDevices", {}) ?? {};
        findHelper();
        checkFirewall();
        checkInstallTools();
        Proc.runCommand("cast.findPacman", ["test", "-x", "/usr/bin/pacman"], (out, code) => root.onArch = code === 0);
        Proc.runCommand("cast.findAurHelper", ["sh", "-c", "command -v paru || command -v yay || true"], out => {
            const found = out.trim().split("/").pop();
            root.aurFound = !!found;
            if (found)
                root.aurHelper = found;
        });
    }

    // A helper path set in Settings wins (another install location); then a
    // build from this repo's ./dev script, then PATH, then ~/.local/share/dms/cast/bin.
    // Only the newest lookup counts: the setting can arrive while an earlier one still runs.
    property int _lookup: 0

    function findHelper() {
        helperOutdated = false;
        const lookup = ++_lookup;
        const use = path => {
            if (lookup === root._lookup)
                root.useHelper(path);
        };
        if (customHelper) {
            Proc.runCommand("cast.findCustom", ["test", "-x", customHelper], (out, code) => use(code === 0 ? root.customHelper : ""));
            return;
        }
        Proc.runCommand("cast.findDev", ["test", "-x", devHelper], (out, code) => {
            if (code === 0) {
                use(root.devHelper);
                return;
            }
            Proc.runCommand("cast.findHelper", ["sh", "-c", "command -v cast-helper || true"], stdout => {
                const onPath = stdout.trim();
                if (onPath) {
                    use(onPath);
                    return;
                }
                Proc.runCommand("cast.findBundled", ["test", "-x", root.bundledHelper], (out, code) => use(code === 0 ? root.bundledHelper : ""));
            });
        });
    }

    function useHelper(path) {
        helperPath = path;
        helperResolved = true;
        if (!path) {
            deps = [];
            missing = [];
            helperEncoder = "";
            helperVersion = "";
            helperSpeaks = 0;
            checked = false;
        }
        ensureRunningIfWanted();
    }

    // A running helper finishes and the next one starts from the new path.
    onCustomHelperChanged: {
        if (helper.running)
            helper.stdinEnabled = false;
        findHelper();
    }

    function ensureRunningIfWanted() {
        if (wanted)
            ensureRunning();
    }

    FolderListModel {
        id: folderModel

        folder: ""
        showDirs: false
        showHidden: false
        caseSensitive: false
        sortField: FolderListModel.Name
        nameFilters: root.imageExtensions.concat(root.videoExtensions, root.audioExtensions).map(e => "*." + e)
        onStatusChanged: {
            if (status === FolderListModel.Ready && folder.toString() !== "")
                root.collectFolder();
        }
    }

    Process {
        id: helper

        command: [root.helperPath, "attach"]
        stdinEnabled: true

        onStarted: {
            console.info("cast: helper started:", root.helperPath);
            root.note("helper started");
            root._thumbPending = {};
            // hello goes first, so a cast queued while the helper started has this plugin as its owner.
            const first = [
                {
                    "cmd": "hello",
                    "client": root.clientId,
                    "name": "Dux Shell"
                },
                {
                    "cmd": "check"
                }
            ];
            if (root.discoveryWanted)
                first.push({
                    "cmd": "discover",
                    "on": true
                });
            if (root.detailedLogging)
                first.push({
                    "cmd": "debug",
                    "on": true
                });
            root._queue = first.map(m => JSON.stringify(m) + "\n").concat(root._queue);
            root.flush();
        }

        onExited: (exitCode, exitStatus) => {
            console.info("cast: helper exited with", exitCode);
            root.note("helper exited with " + exitCode);
            const wasWanted = root.wanted;
            root.session = null;
            root.starting = false;
            root.devices = [];
            root.noCast = [];
            root._queue = [];
            if (!root.wanted)
                root.thumbs = {};
            if (root._swappingHelper) {
                root._swappingHelper = false;
                root.findHelper();
                return;
            }
            if (exitCode !== 0 && wasWanted)
                root.lastError = {
                    "code": "helperCrashed"
                };
            if (root.wanted && exitCode === 0)
                Qt.callLater(root.ensureRunning);
        }

        stdout: SplitParser {
            onRead: line => root.handle(line)
        }

        stderr: SplitParser {
            onRead: line => console.info("cast-helper:", line)
        }
    }

    LazyLoader {
        active: root.playerOpen

        PlayerWindow {
            service: root
        }
    }

    // AirPlay asks for its code before doubletake opens the screen picker, and
    // the popout has already closed by then; this small window asks instead.
    readonly property bool airplayPairing: session?.protocol === "airplay" && session?.phase === "pairing"

    LazyLoader {
        active: root.airplayPairing

        PairWindow {
            service: root
        }
    }

    // A command to copy, such as installing missing packages.
    component CommandRow: Row {
        id: commandRow

        property string command: ""
        // A short label in front, such as which hardware the command is for.
        property string label: ""
        // A web page instead of a command: it opens rather than being copied.
        readonly property bool isLink: /^https?:\/\//.test(command)

        visible: command !== ""
        height: visible ? implicitHeight : 0
        spacing: Theme.spacingS

        StyledText {
            id: commandLabel
            anchors.verticalCenter: parent.verticalCenter
            visible: commandRow.label !== ""
            text: commandRow.label
            font.pixelSize: Theme.fontSizeSmall
            font.weight: Theme.fontWeightMedium
            color: Theme.surfaceText
        }

        DActionButton {
            id: copyButton
            anchors.verticalCenter: parent.verticalCenter
            iconName: commandRow.isLink ? "open_in_new" : "content_copy"
            iconSize: Theme.iconSizeSmall
            tooltipText: commandRow.isLink ? I18n.trFor("cast", "Open") : I18n.trFor("cast", "Copy install command")
            Accessible.name: tooltipText
            onClicked: {
                if (commandRow.isLink)
                    Qt.openUrlExternally(commandRow.command);
                else
                    Quickshell.execDetached(["dms", "cl", "copy", commandRow.command]);
            }
        }
    }

    // Extra steps a distro needs beyond installing a package, for the given dependency ids.
    component PackageHints: Column {
        id: hints

        property var service: null
        property var ids: []
        readonly property var list: service?.hintsFor(ids) ?? []

        visible: list.length > 0
        height: visible ? implicitHeight : 0
        spacing: Theme.spacingXS

        Repeater {
            model: hints.list

            Column {
                id: hint
                required property var modelData

                width: hints.width
                spacing: Theme.spacingXS

                StyledText {
                    width: parent.width
                    text: hint.modelData.text
                    wrapMode: Text.WordWrap
                    font.pixelSize: Theme.fontSizeSmall
                    color: Theme.surfaceVariantText
                }

                Repeater {
                    model: hint.modelData.commands

                    CommandRow {
                        required property var modelData

                        width: hint.width
                        label: modelData.label
                        command: modelData.command
                    }
                }
            }
        }
    }

    // A photo, or a video's thumbnail from the helper, with an icon until it's there.
    component Thumb: StyledRect {
        id: thumb

        required property var service
        property string path: ""
        property string kind: ""
        property bool missing: false
        property int sourceSize: 256
        property int fillMode: Image.PreserveAspectCrop

        readonly property string source: missing ? "" : kind === "image" ? service.fileUrl(path) : (service.thumbs[path] ?? "")

        color: Theme.surfaceContainerHighest
        clip: true

        function fetch() {
            if ((kind === "video" || kind === "audio") && !missing && !service.isUrl(path))
                service.requestThumbnail(path);
        }

        onPathChanged: fetch()
        onKindChanged: fetch()
        onMissingChanged: fetch()
        Component.onCompleted: fetch()

        Image {
            id: image
            anchors.fill: parent
            source: thumb.source
            sourceSize.width: thumb.sourceSize
            sourceSize.height: thumb.sourceSize
            asynchronous: true
            fillMode: thumb.fillMode
            visible: status === Image.Ready
        }

        DIcon {
            anchors.centerIn: parent
            visible: image.status !== Image.Ready && (thumb.path !== "" || thumb.missing)
            name: thumb.missing ? "broken_image" : thumb.kind === "video" ? "movie" : thumb.kind === "audio" ? "music_note" : "image"
            size: Math.min(Theme.iconSize, thumb.height * 0.6)
            color: thumb.missing ? Theme.error : Theme.surfaceVariantText
        }
    }

    // Clicks and drag to reorder over a list or grid of a show's items. The view
    // scrolls while the pointer is near its edge, so an item can go anywhere.
    component ReorderArea: MouseArea {
        id: area

        required property Flickable view
        required property var slotAt // content x, y → the gap the item drops into, 0 to count
        property bool horizontal: false
        property int from: -1
        property int to: -1
        property point pointer
        property point pressedAt
        property bool wasDrag: false
        readonly property bool dragging: from >= 0
        readonly property real edge: Theme.iconSize * 2

        signal chosen(int index)
        signal moved(int from, int to)
        signal menuRequested(int index, real x, real y)

        function retarget() {
            to = slotAt(pointer.x + view.contentX, pointer.y + view.contentY);
        }

        acceptedButtons: Qt.LeftButton | Qt.RightButton
        cursorShape: dragging ? Qt.ClosedHandCursor : Qt.PointingHandCursor
        preventStealing: true
        onPressed: mouse => {
            pressedAt = Qt.point(mouse.x, mouse.y);
            wasDrag = false;
        }
        onPositionChanged: mouse => {
            if (!(mouse.buttons & Qt.LeftButton))
                return;
            pointer = Qt.point(mouse.x, mouse.y);
            if (!dragging) {
                if (Math.hypot(mouse.x - pressedAt.x, mouse.y - pressedAt.y) < Qt.styleHints.startDragDistance)
                    return;
                from = view.indexAt(pressedAt.x + view.contentX, pressedAt.y + view.contentY);
                if (from < 0)
                    return;
            }
            retarget();
        }
        onReleased: {
            wasDrag = dragging;
            if (dragging && to >= 0 && to !== from && to !== from + 1)
                moved(from, to > from ? to - 1 : to);
            from = -1;
            to = -1;
        }
        onCanceled: {
            from = -1;
            to = -1;
        }
        onClicked: mouse => {
            if (wasDrag)
                return;
            const index = view.indexAt(mouse.x + view.contentX, mouse.y + view.contentY);
            if (index < 0)
                return;
            if (mouse.button === Qt.RightButton)
                menuRequested(index, mouse.x, mouse.y);
            else
                chosen(index);
        }

        FrameAnimation {
            readonly property real along: area.horizontal ? area.pointer.x : area.pointer.y
            readonly property real length: area.horizontal ? area.width : area.height
            readonly property int direction: along < area.edge ? -1 : along > length - area.edge ? 1 : 0

            running: area.dragging && direction !== 0
            onTriggered: {
                const v = area.view;
                const step = direction * area.edge * 6 * frameTime;
                if (area.horizontal)
                    v.contentX = Math.max(v.originX, Math.min(v.originX + Math.max(0, v.contentWidth - v.width), v.contentX + step));
                else
                    v.contentY = Math.max(v.originY, Math.min(v.originY + Math.max(0, v.contentHeight - v.height), v.contentY + step));
                area.retarget();
            }
        }
    }

    // Inside a dropdown: its whole value on a long hover, when the value doesn't fit.
    component FullValueTip: Item {
        id: tip

        readonly property Item dropdown: parent
        readonly property bool cut: metrics.width > dropdown.width - Theme.iconSize - Theme.spacingM * 2

        anchors.fill: parent

        StyledTextMetrics {
            id: metrics
            text: tip.dropdown.currentValue
            font.pixelSize: Theme.fontSizeMedium
        }

        HoverHandler {
            onHoveredChanged: hovered ? host.schedule() : host.dismiss()
        }

        DTooltipHost {
            id: host
            target: tip.dropdown
            text: tip.cut ? tip.dropdown.currentValue : ""
        }
    }

    // DMenu here and in the show picker: an in-window menu with dividers,
    // which DDropdown doesn't have.
    // Right-click actions on a show item: show it now, right after the current
    // one, at the end, or take it out. Moves reach a running show right away.
    component ItemMenu: DMenu {
        id: itemMenu

        property var player: null
        property int index: -1
        readonly property var service: player?.service ?? null
        readonly property int count: player?.items.length ?? 0
        readonly property var item: player?.items[index] ?? null
        readonly property bool photo: item?.kind === "image"
        // "Next" means after what the device shows, or after the selection when nothing plays.
        readonly property int after: player?.selected ?? -1

        function openFor(i, x, y) {
            index = i;
            openAt(x, y);
        }

        DMenuItem {
            iconName: "play_arrow"
            text: itemMenu.photo ? I18n.trFor("cast", "Show now") : I18n.trFor("cast", "Play now")
            enabled: !!itemMenu.player?.device && !(itemMenu.item?.missing ?? true) && itemMenu.index !== itemMenu.player.deviceIndex
            onClicked: {
                itemMenu.close();
                itemMenu.service.showNow(itemMenu.index);
            }
        }

        DMenuItem {
            iconName: "queue_play_next"
            text: itemMenu.photo ? I18n.trFor("cast", "Show next") : I18n.trFor("cast", "Play next")
            enabled: itemMenu.index !== itemMenu.after && itemMenu.index !== itemMenu.after + 1
            onClicked: {
                itemMenu.close();
                itemMenu.service.moveItem(itemMenu.index, itemMenu.index > itemMenu.after ? itemMenu.after + 1 : itemMenu.after);
            }
        }

        DMenuItem {
            iconName: "low_priority"
            text: itemMenu.photo ? I18n.trFor("cast", "Show last") : I18n.trFor("cast", "Play last")
            enabled: itemMenu.index < itemMenu.count - 1
            onClicked: {
                itemMenu.close();
                itemMenu.service.moveItem(itemMenu.index, itemMenu.count - 1);
            }
        }

        DMenuDivider {}

        DMenuItem {
            iconName: "delete"
            danger: true
            text: I18n.trFor("cast", "Remove from the show")
            onClicked: {
                itemMenu.close();
                itemMenu.service.removeItem(itemMenu.index);
            }
        }
    }

    component PairWindow: ShellWidgets.DFloatingWindow {
        id: pairWin

        required property var service
        readonly property bool password: service.session?.credential === "password"
        // Pair or Cancel answer the prompt; closing the window otherwise cancels the cast.
        property bool answered: false

        function submit() {
            if (codeField.text === "")
                return;
            answered = true;
            service.pair(codeField.text);
        }

        title: I18n.trFor("cast", "Pair with AirPlay")
        implicitWidth: Math.round(Theme.fontSizeMedium * 30)
        implicitHeight: pairLayout.implicitHeight + Theme.spacingL * 2
        visible: true
        onClosed: {
            if (!answered)
                service.stopCast();
        }

        FloatingWindowControls {
            id: pairControls
            targetWindow: pairWin
        }

        Column {
            id: pairLayout
            anchors.fill: parent
            anchors.margins: Theme.spacingL
            spacing: Theme.spacingM

            DWindowHeader {
                width: parent.width
                controls: pairControls
                title: I18n.trFor("cast", "Pair with %1").arg(pairWin.service.sessionDevice?.name ?? "")
                subtitle: pairWin.password ? I18n.trFor("cast", "Enter the AirPlay password") : I18n.trFor("cast", "Enter the code shown on the screen")
                titleAlignment: Text.AlignLeft
                onCloseRequested: {
                    pairWin.answered = true;
                    pairWin.service.stopCast();
                }
            }

            DTextField {
                id: codeField
                width: parent.width
                placeholderText: pairWin.password ? I18n.trFor("cast", "Password") : I18n.trFor("cast", "Code")
                echoMode: pairWin.password ? TextInput.Password : TextInput.Normal
                validator: RegularExpressionValidator {
                    regularExpression: pairWin.password ? /.*/ : /\d{0,8}/
                }
                onAccepted: pairWin.submit()
                Component.onCompleted: forceActiveFocus()
            }

            Row {
                anchors.right: parent.right
                spacing: Theme.spacingS

                DButton {
                    text: I18n.trFor("cast", "Cancel")
                    backgroundColor: Theme.secondaryContainer
                    textColor: Theme.onSecondaryContainer
                    onClicked: {
                        pairWin.answered = true;
                        pairWin.service.stopCast();
                    }
                }

                DButton {
                    text: I18n.trFor("cast", "Pair")
                    enabled: codeField.text !== ""
                    onClicked: pairWin.submit()
                }
            }
        }
    }

    component PlayerWindow: ShellWidgets.DFloatingWindow {
        id: win

        required property var service

        readonly property var items: service.library.items
        readonly property bool empty: items.length === 0
        // The start page: saved shows and recent folders.
        property bool home: false
        // A show the user started stays open while it's still empty.
        readonly property bool showHome: empty && !service.library.draft || home
        readonly property int missingCount: items.filter(i => i.missing).length
        // While the show plays, the selection is what the device shows.
        readonly property int selected: deviceIndex >= 0 ? deviceIndex : Math.min(Math.max(0, service.librarySelect), items.length - 1)
        readonly property var selectedItem: items[selected] ?? null
        readonly property var selectedEntry: entryFor(selectedItem)
        // A failed start, or the selected item failing for a missing package.
        readonly property var notice: {
            if (service.lastError)
                return service.lastError;
            if (selectedEntry?.status === "failed" && selectedEntry.error === "missingDependency")
                return {
                    "code": "missingDependency",
                    "feature": selectedEntry.feature,
                    "missing": selectedEntry.missing,
                    "deps": selectedEntry.deps
                };
            return null;
        }
        // What the device shows: the running show's item, or the single file played from the panel.
        readonly property int deviceIndex: {
            const path = service.showingLibrary ? service.itemKey(service.currentItem) : "";
            return path ? items.findIndex(i => i.path === path) : -1;
        }
        readonly property var device: service.playerDevice
        readonly property string deviceName: device?.name ?? I18n.trFor("cast", "cast device")
        property bool gridMode: false
        property string pickMode: "files"

        // Ticks the countdown and the seek position, only while something moves on screen.
        property double now: Date.now()

        // The running queue's entry for a show item, live from the helper's state.
        function entryFor(item) {
            if (!item || !service.showingLibrary)
                return null;
            const index = service.queueIndexOf[item.path];
            return index === undefined ? null : (service.sessionQueue[index] ?? null);
        }

        function cachedAhead() {
            let n = 0;
            for (let i = service.sessionIndex + 1; i < service.sessionQueue.length && n < 9; i++) {
                if (service.sessionQueue[i].status !== "ready")
                    break;
                n++;
            }
            return n;
        }

        function pick(mode) {
            pickMode = mode;
            pickerLoader.active = true;
            pickerLoader.item?.open();
        }

        // From the start page: an empty new show, or one from a folder or playlist.
        function startShow(mode) {
            service.newShow();
            home = false;
            if (mode)
                pick(mode);
        }

        // Clicking an item of the running show shows it on the device; otherwise it picks where Play starts.
        function choose(index) {
            if (service.showingLibrary)
                service.showNow(index);
            else
                service.librarySelect = index;
        }

        title: I18n.trFor("cast", "Player")
        implicitWidth: Math.round(Theme.fontSizeMedium * 68)
        implicitHeight: heightWithin(Math.round(Theme.fontSizeMedium * 50), Theme.spacingXL * 2)
        minimumSize: Qt.size(Math.round(Theme.fontSizeMedium * 44), Math.round(Theme.fontSizeMedium * 34))
        visible: true
        onClosed: service.closePlayer()

        Timer {
            interval: 1000
            repeat: true
            running: win.visible && (win.service.slideshowRunning || (win.service.hasTimeline && win.service.mediaPlaying))
            onTriggered: win.now = Date.now()
        }

        FloatingWindowControls {
            id: windowControls
            targetWindow: win
        }

        Loader {
            id: pickerLoader
            active: false
            sourceComponent: FileBrowserSurfaceModal {
                browserTitle: {
                    switch (win.pickMode) {
                    case "folder":
                        return I18n.trFor("cast", "Add a folder");
                    case "playlist":
                        return I18n.trFor("cast", "Open a playlist");
                    }
                    return I18n.trFor("cast", "Add files");
                }
                bucket: "cast"
                folderMode: win.pickMode === "folder"
                multiple: win.pickMode === "files"
                filters: win.pickMode === "playlist" ? win.service.playlistExtensions.map(e => "*." + e) : win.service.pickerFilters
                onAccepted: paths => {
                    if (win.pickMode === "folder")
                        win.service.loadFolder(paths[0], "", true);
                    else
                        win.service.addFiles(paths);
                }
            }
        }

        DropArea {
            anchors.fill: parent
            onDropped: drop => {
                const paths = (drop.urls ?? []).map(u => decodeURIComponent(u.toString().replace("file://", "")));
                if (win.home)
                    win.service.newShow();
                win.home = false;
                win.service.addFiles(paths);
            }
        }

        Column {
            id: layout
            anchors.fill: parent
            spacing: 0

            DWindowHeader {
                id: header
                width: parent.width
                controls: windowControls
                title: I18n.trFor("cast", "Player")
                subtitle: {
                    if (win.showHome)
                        return I18n.trFor("cast", "Shows");
                    const parts = [I18n.trFor("cast", "%1 items").arg(win.items.length)];
                    if (win.missingCount > 0)
                        parts.push(I18n.trFor("cast", "%1 not found").arg(win.missingCount));
                    return parts.join(" · ");
                }
                titleAlignment: Text.AlignLeft
                onCloseRequested: win.service.closePlayer()
            }

            // Back to all shows, the show switcher, and what goes into the show.
            Item {
                id: toolbar
                visible: !win.showHome
                width: parent.width
                height: Theme.buttonHeightM + Theme.spacingS

                Row {
                    x: Theme.windowInset
                    height: Theme.buttonHeightM
                    spacing: Theme.spacingS

                    DActionButton {
                        anchors.verticalCenter: parent.verticalCenter
                        iconName: "arrow_back"
                        tooltipText: I18n.trFor("cast", "All shows")
                        Accessible.name: tooltipText
                        onClicked: win.home = true
                    }

                    DButton {
                        id: showButton
                        anchors.verticalCenter: parent.verticalCenter
                        buttonHeight: Theme.buttonHeightXS
                        iconName: "video_library"
                        text: win.service.showName(win.service.library.title, win.items.map(i => i.name))
                        backgroundColor: Theme.secondaryContainer
                        textColor: Theme.onSecondaryContainer
                        onClicked: showMenu.open()

                        // The playing show, the open one and the recent ones, then a new one.
                        DMenu {
                            id: showMenu
                            y: showButton.height + Theme.spacingXS
                            width: Math.max(showButton.width, Math.round(Theme.fontSizeMedium * 20))

                            Repeater {
                                model: win.service.showChoices

                                DMenuItem {
                                    required property var modelData

                                    iconName: modelData.id === win.service.playingShowId && win.service.queueFromLibrary && win.service.isMedia ? "cast" : "video_library"
                                    text: win.service.showName(modelData.title, modelData.paths.map(p => win.service.baseName(p)))
                                    checked: modelData.id === win.service.library.id
                                    onClicked: {
                                        showMenu.close();
                                        win.service.openRecent(modelData);
                                    }
                                }
                            }

                            DMenuDivider {}

                            DMenuItem {
                                iconName: "add"
                                text: I18n.trFor("cast", "Start New Show")
                                onClicked: {
                                    showMenu.close();
                                    win.service.newShow();
                                }
                            }
                        }
                    }
                }

                Row {
                    anchors.right: parent.right
                    anchors.rightMargin: Theme.windowInset
                    height: Theme.buttonHeightM
                    spacing: Theme.spacingS

                    DButton {
                        anchors.verticalCenter: parent.verticalCenter
                        buttonHeight: Theme.buttonHeightXS
                        iconName: "add"
                        text: I18n.trFor("cast", "Add files")
                        backgroundColor: Theme.secondaryContainer
                        textColor: Theme.onSecondaryContainer
                        onClicked: win.pick("files")
                    }

                    DButton {
                        anchors.verticalCenter: parent.verticalCenter
                        buttonHeight: Theme.buttonHeightXS
                        iconName: "create_new_folder"
                        text: I18n.trFor("cast", "Add a folder")
                        backgroundColor: Theme.secondaryContainer
                        textColor: Theme.onSecondaryContainer
                        onClicked: win.pick("folder")
                    }

                    DButtonGroup {
                        anchors.verticalCenter: parent.verticalCenter
                        size: "small"
                        iconOnly: true
                        checkEnabled: false
                        model: [
                            {
                                "icon": "view_carousel",
                                "tooltip": I18n.trFor("cast", "Filmstrip")
                            },
                            {
                                "icon": "grid_view",
                                "tooltip": I18n.trFor("cast", "Grid")
                            }
                        ]
                        currentIndex: win.gridMode ? 1 : 0
                        onSelectionChanged: (index, selected) => {
                            if (selected)
                                win.gridMode = index === 1;
                        }
                    }
                }
            }

            // Start page: a new show, saved shows and recent folders.
            DFlickable {
                visible: win.showHome
                width: parent.width
                height: parent.height - header.height
                contentHeight: homePage.implicitHeight + Theme.spacingXL * 2
                clip: true

                Column {
                    id: homePage
                    y: Theme.spacingXL
                    width: Math.min(parent.width - Theme.spacingL * 2, Theme.fontSizeMedium * 38)
                    x: (parent.width - width) / 2
                    spacing: Theme.groupedListGap

                    CcEmptyState {
                        width: parent.width
                        iconName: "photo_library"
                        title: I18n.trFor("cast", "Show something on %1").arg(win.deviceName)
                    }

                    Row {
                        anchors.horizontalCenter: parent.horizontalCenter
                        spacing: Theme.spacingM

                        DFab {
                            iconName: "add"
                            text: I18n.trFor("cast", "New show")
                            onClicked: win.startShow("")
                        }

                        DButton {
                            anchors.verticalCenter: parent.verticalCenter
                            buttonHeight: Theme.buttonHeightM
                            iconName: "folder_open"
                            text: I18n.trFor("cast", "From a folder")
                            backgroundColor: Theme.secondaryContainer
                            textColor: Theme.onSecondaryContainer
                            onClicked: win.startShow("folder")
                        }

                        DButton {
                            anchors.verticalCenter: parent.verticalCenter
                            buttonHeight: Theme.buttonHeightM
                            iconName: "queue_music"
                            text: I18n.trFor("cast", "Open a playlist")
                            backgroundColor: Theme.secondaryContainer
                            textColor: Theme.onSecondaryContainer
                            onClicked: win.startShow("playlist")
                        }
                    }

                    Item {
                        width: parent.width
                        height: Theme.spacingL
                    }

                    CcGroup {
                        id: continueGroup

                        readonly property var last: win.service.recentShows[0] ?? null
                        readonly property bool playing: !!last && win.service.queueFromLibrary && win.service.isMedia && last.id === win.service.playingShowId

                        visible: !!last && (playing || last.index > 0)

                        CcListRow {
                            iconName: continueGroup.playing ? "cast" : "play_circle"
                            iconColor: Theme.primary
                            title: continueGroup.last ? win.service.showName(continueGroup.last.title, continueGroup.last.paths.map(p => win.service.baseName(p))) : ""
                            subtitle: {
                                const last = continueGroup.last;
                                if (!last)
                                    return "";
                                if (continueGroup.playing)
                                    return I18n.trFor("cast", "Playing on %1").arg(win.service.sessionDevice?.name ?? win.deviceName);
                                return I18n.trFor("cast", "Stopped at %1 of %2").arg(last.index + 1).arg(last.paths.length);
                            }

                            DButton {
                                anchors.verticalCenter: parent.verticalCenter
                                buttonHeight: Theme.buttonHeightXS
                                iconName: continueGroup.playing ? "arrow_forward" : "play_arrow"
                                text: continueGroup.playing ? I18n.trFor("cast", "Open") : I18n.trFor("cast", "Continue")
                                enabled: continueGroup.playing || !!win.device
                                onClicked: {
                                    if (continueGroup.playing)
                                        win.service.openRecent(continueGroup.last);
                                    else
                                        win.service.continueShow(continueGroup.last);
                                    win.home = false;
                                }
                            }
                        }
                    }

                    CcSectionLabel {
                        visible: savedRepeater.count > 0
                        text: I18n.trFor("cast", "Saved shows")
                    }

                    CcGroup {
                        visible: savedRepeater.count > 0

                        Repeater {
                            id: savedRepeater
                            model: Object.keys(win.service.savedShows).sort((a, b) => a.localeCompare(b))

                            CcListRow {
                                id: savedRow
                                required property var modelData

                                iconName: "video_library"
                                title: modelData
                                subtitle: I18n.trFor("cast", "%1 items").arg((win.service.savedShows[modelData] ?? []).length)
                                clickable: true
                                onClicked: {
                                    win.service.openShow(modelData);
                                    win.home = false;
                                }

                                DActionButton {
                                    anchors.verticalCenter: parent.verticalCenter
                                    iconName: "delete"
                                    tooltipText: I18n.trFor("cast", "Delete show")
                                    Accessible.name: tooltipText
                                    onClicked: win.service.deleteShow(savedRow.modelData)
                                }
                            }
                        }
                    }

                    CcSectionLabel {
                        visible: win.service.showChoices.length > 0
                        text: I18n.trFor("cast", "Recent shows")
                    }

                    CcGroup {
                        visible: win.service.showChoices.length > 0

                        Repeater {
                            model: win.service.showChoices

                            CcListRow {
                                id: recentRow
                                required property var modelData
                                readonly property bool playing: modelData.id === win.service.playingShowId && win.service.queueFromLibrary && win.service.isMedia

                                iconName: playing ? "cast" : modelData.folder ? "folder" : modelData.saved ? "video_library" : "playlist_play"
                                iconColor: playing ? Theme.primary : Theme.surfaceVariantText
                                title: win.service.showName(modelData.title, modelData.paths.map(p => win.service.baseName(p)))
                                subtitle: {
                                    if (playing)
                                        return I18n.trFor("cast", "%1 items · playing").arg(modelData.paths.length);
                                    if (modelData.index > 0)
                                        return I18n.trFor("cast", "%1 items · stopped at %2").arg(modelData.paths.length).arg(modelData.index + 1);
                                    return I18n.trFor("cast", "%1 items").arg(modelData.paths.length);
                                }
                                clickable: true
                                onClicked: {
                                    win.service.openRecent(modelData);
                                    win.home = false;
                                }

                                DActionButton {
                                    anchors.verticalCenter: parent.verticalCenter
                                    visible: !recentRow.playing
                                    iconName: "delete"
                                    tooltipText: I18n.trFor("cast", "Remove from recent shows")
                                    Accessible.name: tooltipText
                                    onClicked: win.service.forgetShow(recentRow.modelData.id)
                                }
                            }
                        }
                    }
                }
            }

            // Grid of the whole show; drag a tile to reorder.
            Item {
                visible: !win.showHome && win.gridMode
                width: parent.width
                height: parent.height - header.height - toolbar.height - Theme.windowInset

                DGridView {
                    id: grid
                    x: Theme.windowInset
                    width: parent.width - Theme.windowInset * 2
                    height: parent.height
                    clip: true
                    readonly property int columns: Math.max(3, Math.floor(width / (Theme.fontSizeMedium * 11)))
                    readonly property real thumbHeight: (cellWidth - Theme.spacingXS * 2) * 0.66
                    cellWidth: width / columns
                    cellHeight: cellWidth * 0.75 + Theme.fontSizeSmall + Theme.spacingS
                    model: win.gridMode ? win.items : []

                    delegate: Item {
                        id: cell
                        required property var modelData
                        required property int index

                        width: grid.cellWidth
                        height: grid.cellHeight
                        opacity: gridReorder.from === index ? 0.4 : 1

                        Thumb {
                            id: cellThumb
                            service: win.service
                            path: cell.modelData.path
                            kind: cell.modelData.kind
                            missing: cell.modelData.missing
                            x: Theme.spacingXS
                            width: parent.width - Theme.spacingXS * 2
                            height: grid.thumbHeight
                            radius: Theme.cornerRadiusM
                            border.width: cell.index === win.selected || cell.index === win.deviceIndex ? Theme.focusRingWidth : 0
                            border.color: cell.index === win.deviceIndex ? Theme.primary : Theme.surfaceText
                        }

                        StyledText {
                            anchors.top: cellThumb.bottom
                            anchors.topMargin: Theme.spacingXS
                            x: Theme.spacingXS
                            width: cellThumb.width
                            text: cell.modelData.name
                            elide: Text.ElideRight
                            font.pixelSize: Theme.fontSizeSmall
                            color: cell.modelData.missing ? Theme.error : Theme.surfaceVariantText
                        }
                    }
                }

                ReorderArea {
                    id: gridReorder

                    anchors.fill: grid
                    view: grid
                    slotAt: (x, y) => {
                        const column = Math.max(0, Math.min(grid.columns, Math.round(x / grid.cellWidth)));
                        const row = Math.max(0, Math.floor(y / grid.cellHeight));
                        return Math.min(grid.count, row * grid.columns + column);
                    }
                    onChosen: index => {
                        win.choose(index);
                        win.gridMode = false;
                    }
                    onMoved: (from, to) => win.service.moveItem(from, to)
                    onMenuRequested: (index, x, y) => gridMenu.openFor(index, x, y)

                    ItemMenu {
                        id: gridMenu
                        player: win
                    }

                    StyledRect {
                        visible: gridReorder.dragging && gridReorder.to >= 0
                        x: Math.max(0, gridReorder.to % grid.columns * grid.cellWidth - width / 2)
                        y: Math.floor(gridReorder.to / grid.columns) * grid.cellHeight - grid.contentY
                        width: Theme.focusRingWidth * 2
                        height: grid.thumbHeight
                        radius: width / 2
                        color: Theme.primary
                    }

                    Thumb {
                        readonly property var item: win.items[gridReorder.from] ?? null

                        visible: gridReorder.dragging
                        service: win.service
                        path: item?.path ?? ""
                        kind: item?.kind ?? ""
                        missing: item?.missing ?? false
                        x: gridReorder.pointer.x - width / 2
                        y: gridReorder.pointer.y - height / 2
                        width: grid.cellWidth - Theme.spacingXS * 2
                        height: grid.thumbHeight
                        radius: Theme.cornerRadiusM
                        opacity: 0.8
                    }
                }
            }

            // Stage, side panel, transport and filmstrip.
            Item {
                visible: !win.showHome && !win.gridMode
                width: parent.width
                height: parent.height - header.height - toolbar.height

                Row {
                    id: top
                    x: Theme.windowInset
                    width: parent.width - Theme.windowInset * 2
                    height: parent.height - transport.height - strip.height - Theme.spacingM * 3
                    spacing: Theme.spacingL

                    // The big preview is what the device shows while the show plays, and where Play starts otherwise.
                    Item {
                        id: stage

                        readonly property bool isOnDevice: win.selected === win.deviceIndex

                        width: parent.width - side.width - parent.spacing
                        height: parent.height

                        // The whole photo, letterboxed as the device shows it.
                        Thumb {
                            service: win.service
                            width: parent.width
                            height: parent.height - (metaRow.visible ? metaRow.height + Theme.spacingM : 0)
                            radius: Theme.cornerRadiusXL
                            path: win.selectedItem?.path ?? ""
                            kind: win.selectedItem?.kind ?? ""
                            missing: win.selectedItem?.missing ?? false
                            sourceSize: 1600
                            fillMode: Image.PreserveAspectFit

                            StyledRect {
                                visible: stage.isOnDevice
                                x: Theme.spacingM
                                y: Theme.spacingM
                                width: tagRow.implicitWidth + Theme.spacingM * 2
                                height: Theme.buttonHeightXS
                                radius: height / 2
                                color: Theme.primaryContainer

                                Row {
                                    id: tagRow
                                    anchors.centerIn: parent
                                    spacing: Theme.spacingXS

                                    DIcon {
                                        anchors.verticalCenter: parent.verticalCenter
                                        name: "cast"
                                        size: Theme.iconSizeSmall
                                        color: Theme.onPrimaryContainer
                                    }

                                    StyledText {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: I18n.trFor("cast", "On %1").arg(win.deviceName)
                                        font.pixelSize: Theme.fontSizeSmall
                                        font.weight: Theme.fontWeightMedium
                                        color: Theme.onPrimaryContainer
                                    }
                                }
                            }

                            CcEmptyState {
                                visible: win.empty
                                anchors.centerIn: parent
                                width: parent.width - Theme.spacingXL * 2
                                iconName: "add_photo_alternate"
                                title: I18n.trFor("cast", "Add files or a folder to this show")
                            }
                        }

                        Row {
                            id: metaRow
                            visible: !win.empty
                            anchors.bottom: parent.bottom
                            width: parent.width
                            spacing: Theme.spacingM

                            Column {
                                width: parent.width - removeButton.width - parent.spacing
                                anchors.verticalCenter: parent.verticalCenter

                                StyledText {
                                    width: parent.width
                                    text: win.selectedEntry?.title || (win.selectedItem?.name ?? "")
                                    elide: Text.ElideMiddle
                                    font.pixelSize: Theme.fontSizeMedium
                                    font.weight: Theme.fontWeightMedium
                                    color: Theme.surfaceText
                                }

                                StyledText {
                                    width: parent.width
                                    text: {
                                        const pos = I18n.trFor("cast", "%1 of %2").arg(win.selected + 1).arg(win.items.length);
                                        const entry = win.selectedEntry;
                                        if (win.selectedItem?.missing)
                                            return pos + " · " + I18n.trFor("cast", "Not found");
                                        if (entry?.status === "failed")
                                            return pos + " · " + win.service.itemErrorText(entry);
                                        if (entry?.status === "preparing")
                                            return pos + " · " + I18n.trFor("cast", "Preparing... %1%").arg(Math.round((entry.progress ?? 0) * 100));
                                        if (win.selectedEntry?.artist)
                                            return pos + " · " + win.selectedEntry.artist;
                                        return pos;
                                    }
                                    elide: Text.ElideRight
                                    font.pixelSize: Theme.fontSizeSmall
                                    color: win.selectedItem?.missing ? Theme.error : Theme.surfaceVariantText
                                }
                            }

                            DActionButton {
                                id: removeButton
                                anchors.verticalCenter: parent.verticalCenter
                                iconName: "delete"
                                tooltipText: I18n.trFor("cast", "Remove from the show")
                                Accessible.name: tooltipText
                                onClicked: win.service.removeItem(win.selected)
                            }
                        }
                    }

                    DFlickable {
                        id: side
                        width: Math.round(Theme.fontSizeMedium * 21)
                        height: parent.height
                        contentHeight: sideColumn.implicitHeight
                        clip: true

                        Column {
                            id: sideColumn
                            width: parent.width
                            spacing: Theme.groupedListGap

                            SettingsGroup {
                                visible: !!win.notice

                                SettingsRow {
                                    iconName: "error"
                                    iconColor: Theme.error
                                    title: win.notice ? win.service.errorTitle(win.notice) : ""
                                    subtitle: win.notice ? win.service.errorHint(win.notice) : ""

                                    body: Column {
                                        width: parent.width
                                        spacing: Theme.spacingS

                                        CommandRow {
                                            width: parent.width
                                            label: I18n.trFor("cast", "Install command")
                                            command: win.notice?.code === "missingDependency" ? win.service.installCommand(win.notice.missing, win.notice.deps ?? []) : ""
                                        }

                                        PackageHints {
                                            width: parent.width
                                            service: win.service
                                            ids: win.notice?.code === "missingDependency" ? (win.notice.missing ?? []) : []
                                        }
                                    }
                                }
                            }

                            SettingsGroup {
                                visible: win.service.otherShowPlaying

                                SettingsRow {
                                    iconName: "cast"
                                    title: I18n.trFor("cast", "Playing on %1").arg(win.service.sessionDevice?.name ?? win.deviceName)
                                    subtitle: win.service.playingShow ? win.service.showName(win.service.playingShow.title, win.service.playingShow.paths.map(p => win.service.baseName(p))) : ""

                                    body: DButton {
                                        buttonHeight: Theme.buttonHeightXS
                                        iconName: "arrow_back"
                                        text: I18n.trFor("cast", "Back to the running show")
                                        backgroundColor: Theme.secondaryContainer
                                        textColor: Theme.onSecondaryContainer
                                        onClicked: win.service.openRecent(win.service.playingShow)
                                    }
                                }
                            }

                            SettingsSectionLabel {
                                text: I18n.trFor("cast", "Show")
                                topGap: win.notice || win.service.otherShowPlaying ? SettingsMetrics.sectionLabelTopGap : 0
                            }

                            SettingsGroup {
                                SettingsRow {
                                    body: Row {
                                        width: parent.width
                                        spacing: Theme.spacingS

                                        DTextField {
                                            id: nameField
                                            width: parent.width - saveButton.width - parent.spacing
                                            placeholderText: I18n.trFor("cast", "Name this show")
                                            text: win.service.library.saved
                                            onAccepted: win.service.saveShow(text)
                                        }

                                        DButton {
                                            id: saveButton
                                            anchors.verticalCenter: parent.verticalCenter
                                            buttonHeight: Theme.buttonHeightXS
                                            iconName: "save"
                                            text: I18n.trFor("cast", "Save")
                                            enabled: nameField.text.trim() !== ""
                                            backgroundColor: Theme.secondaryContainer
                                            textColor: Theme.onSecondaryContainer
                                            onClicked: win.service.saveShow(nameField.text)
                                        }
                                    }
                                }
                            }

                            SettingsSectionLabel {
                                text: I18n.trFor("cast", "Playback")
                            }

                            SettingsGroup {
                                SettingsRow {
                                    id: timerRow

                                    readonly property var seconds: [0, 5, 8, 15, 30]
                                    readonly property var labels: seconds.map(n => n === 0 ? I18n.trFor("cast", "Timer off") : I18n.trFor("cast", "Every %1 seconds").arg(n))
                                    readonly property string customLabel: I18n.trFor("cast", "Custom...")
                                    // Custom stays open once picked, and for a time that isn't one of the choices.
                                    property bool customPicked: false
                                    readonly property bool custom: customPicked || !seconds.includes(win.service.slideshowInterval)

                                    body: Row {
                                        width: parent.width
                                        spacing: Theme.spacingL

                                        DIcon {
                                            anchors.verticalCenter: parent.verticalCenter
                                            name: "timer"
                                            size: Theme.iconSize
                                            color: Theme.primary
                                        }

                                        DDropdown {
                                            anchors.verticalCenter: parent.verticalCenter
                                            compactMode: true
                                            dropdownWidth: parent.width - Theme.iconSize - parent.spacing
                                            options: timerRow.labels.concat([timerRow.customLabel])
                                            currentValue: timerRow.custom ? timerRow.customLabel : timerRow.labels[timerRow.seconds.indexOf(win.service.slideshowInterval)]
                                            onValueChanged: value => {
                                                timerRow.customPicked = value === timerRow.customLabel;
                                                if (!timerRow.customPicked)
                                                    win.service.setSlideshowInterval(timerRow.seconds[timerRow.labels.indexOf(value)] ?? 8);
                                            }

                                            FullValueTip {}
                                        }
                                    }
                                }

                                SettingsRow {
                                    id: customRow
                                    visible: timerRow.custom

                                    function apply() {
                                        const n = parseInt(customField.text);
                                        if (n > 0)
                                            win.service.setSlideshowInterval(n);
                                    }

                                    body: Row {
                                        width: parent.width
                                        spacing: Theme.spacingS

                                        DTextField {
                                            id: customField
                                            width: parent.width - customUnit.width - parent.spacing
                                            placeholderText: I18n.trFor("cast", "Seconds per photo")
                                            text: timerRow.seconds.includes(win.service.slideshowInterval) ? "" : String(win.service.slideshowInterval)
                                            validator: IntValidator {
                                                bottom: 1
                                                top: 3600
                                            }
                                            onAccepted: customRow.apply()
                                            onEditingFinished: customRow.apply()
                                        }

                                        StyledText {
                                            id: customUnit
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: I18n.trFor("cast", "seconds")
                                            font.pixelSize: Theme.fontSizeMedium
                                            color: Theme.surfaceVariantText
                                        }
                                    }
                                }

                                SettingsRow {
                                    id: repeatRow

                                    // Off, the show or the current item, once more or until stopped.
                                    readonly property var choices: [["", 0], ["show", 1], ["show", 0], ["item", 1], ["item", 0]]
                                    readonly property var labels: [I18n.trFor("cast", "Repeat off"), I18n.trFor("cast", "Show once more"), I18n.trFor("cast", "Loop the show"), I18n.trFor("cast", "Item once more"), I18n.trFor("cast", "Loop this item")]

                                    body: Row {
                                        width: parent.width
                                        spacing: Theme.spacingL

                                        DIcon {
                                            anchors.verticalCenter: parent.verticalCenter
                                            name: win.service.repeatMode === "item" ? "repeat_one" : "repeat"
                                            size: Theme.iconSize
                                            color: Theme.primary
                                        }

                                        DDropdown {
                                            anchors.verticalCenter: parent.verticalCenter
                                            compactMode: true
                                            dropdownWidth: parent.width - Theme.iconSize - parent.spacing
                                            options: repeatRow.labels
                                            currentValue: repeatRow.labels[repeatRow.choices.findIndex(c => c[0] === win.service.repeatMode && (c[0] === "" || c[1] === win.service.repeatTimes))] ?? repeatRow.labels[0]
                                            onValueChanged: value => {
                                                const choice = repeatRow.choices[repeatRow.labels.indexOf(value)] ?? ["", 0];
                                                win.service.setRepeat(choice[0], choice[1]);
                                            }

                                            FullValueTip {}
                                        }
                                    }
                                }
                            }

                            SettingsSectionLabel {
                                text: I18n.trFor("cast", "Cast to")
                            }

                            SettingsGroup {
                                SettingsRow {
                                    id: deviceRow

                                    // While the show plays, picking a device moves it there.
                                    readonly property var choices: win.service.showingLibrary ? win.service.mediaDevices.filter(d => d.id === win.device?.id || win.service.takesCast(d)) : win.service.mediaDevices
                                    readonly property var labels: win.service.deviceLabels(choices)

                                    body: Row {
                                        width: parent.width
                                        spacing: Theme.spacingL

                                        DIcon {
                                            anchors.verticalCenter: parent.verticalCenter
                                            name: win.service.deviceIcon(win.device)
                                            size: Theme.iconSize
                                            color: Theme.primary
                                        }

                                        DDropdown {
                                            anchors.verticalCenter: parent.verticalCenter
                                            compactMode: true
                                            dropdownWidth: parent.width - Theme.iconSize - parent.spacing
                                            emptyText: I18n.trFor("cast", "No cast devices")
                                            options: deviceRow.labels
                                            currentValue: deviceRow.labels[deviceRow.choices.findIndex(d => d.id === win.device?.id)] ?? ""
                                            onValueChanged: value => {
                                                const target = deviceRow.choices[deviceRow.labels.indexOf(value)];
                                                if (!target)
                                                    return;
                                                win.service.playerDeviceId = target.id;
                                                if (win.service.showingLibrary && target.id !== win.service.session.device)
                                                    win.service.moveTo(target.id);
                                            }

                                            FullValueTip {}
                                        }
                                    }
                                }

                                SettingsRow {
                                    id: volumeRow

                                    readonly property bool muted: (win.service.session?.volume ?? 0) === 0

                                    visible: win.service.showingLibrary && (win.service.session?.canVolume ?? false)

                                    body: Row {
                                        width: parent.width
                                        spacing: Theme.spacingS

                                        DActionButton {
                                            id: muteButton
                                            anchors.verticalCenter: parent.verticalCenter
                                            iconName: volumeRow.muted ? "volume_off" : "volume_up"
                                            iconColor: Theme.primary
                                            tooltipText: volumeRow.muted ? I18n.trFor("cast", "Unmute") : I18n.trFor("cast", "Mute")
                                            Accessible.name: tooltipText
                                            onClicked: win.service.toggleMute()
                                        }

                                        DSlider {
                                            anchors.verticalCenter: parent.verticalCenter
                                            width: parent.width - muteButton.width - parent.spacing
                                            minimum: 0
                                            maximum: 100
                                            // A drag assigns value, which would drop a plain binding and stop
                                            // showing changes made on the device.
                                            Binding on value {
                                                value: Math.round((win.service.session?.volume ?? 0) * 100)
                                                restoreMode: Binding.RestoreNone
                                            }
                                            unit: "%"
                                            onSliderDragFinished: finalValue => win.service.setVolume(finalValue / 100)
                                        }
                                    }
                                }

                                SettingsRow {
                                    visible: win.service.showingLibrary
                                    readonly property int cached: win.service.sessionQueue.length > 0 ? win.cachedAhead() : 0
                                    readonly property bool waiting: win.service.preparing

                                    iconName: waiting ? "hourglass_top" : "bolt"
                                    iconColor: waiting ? Theme.surfaceText : Theme.success
                                    title: {
                                        if (waiting)
                                            return I18n.trFor("cast", "Preparing the next video");
                                        return cached > 0 ? I18n.trFor("cast", "Next %1 cached").arg(cached) : I18n.trFor("cast", "Caching the next items");
                                    }
                                }

                                SettingsRow {
                                    visible: win.service.showingLibrary

                                    DButton {
                                        buttonHeight: Theme.buttonHeightXS
                                        iconName: "stop"
                                        text: I18n.trFor("cast", "Stop casting")
                                        backgroundColor: Theme.errorContainer
                                        textColor: Theme.onErrorContainer
                                        onClicked: win.service.stopCast()
                                    }
                                }
                            }
                        }
                    }
                }

                // Transport: previous, the main action, next, and the countdown or seek bar.
                // A show that isn't playing gets one action instead: start it, or swap it in.
                Row {
                    id: transport
                    x: Theme.windowInset
                    y: top.height + Theme.spacingM
                    width: parent.width - Theme.windowInset * 2
                    height: Theme.buttonHeightM
                    spacing: Theme.spacingS

                    readonly property bool active: win.service.showingLibrary
                    readonly property bool manualPhoto: active && win.service.manualPhoto
                    // Until the device plays what was started, there's nothing to pause yet.
                    readonly property bool loading: active && win.service.mediaLoading

                    DButton {
                        id: startButton
                        visible: !transport.active
                        anchors.verticalCenter: parent.verticalCenter
                        buttonHeight: Theme.buttonHeightM
                        iconName: win.service.otherShowPlaying ? "swap_horiz" : "play_arrow"
                        text: {
                            if (win.service.starting)
                                return I18n.trFor("cast", "Starting...");
                            return win.service.otherShowPlaying ? I18n.trFor("cast", "Switch to this show") : I18n.trFor("cast", "Start show");
                        }
                        enabled: !!win.device && !win.empty && !win.service.starting
                        onClicked: win.service.playLibrary(win.device.id, win.selected)
                    }

                    StyledText {
                        visible: !transport.active && !win.empty
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width - startButton.width - parent.spacing
                        text: I18n.trFor("cast", "From %1 on %2").arg(win.selectedItem?.name ?? "").arg(win.deviceName)
                        elide: Text.ElideMiddle
                        font.pixelSize: Theme.fontSizeSmall
                        color: Theme.surfaceVariantText
                    }

                    DIconButton {
                        visible: transport.active
                        anchors.verticalCenter: parent.verticalCenter
                        iconName: "skip_previous"
                        enabled: win.service.sessionIndex > 0
                        Accessible.name: I18n.trFor("cast", "Previous")
                        onClicked: win.service.mediaCommand("previous")
                    }

                    // Play or pause; in manual mode on a photo it moves on to the next one.
                    DIconButton {
                        visible: transport.active
                        anchors.verticalCenter: parent.verticalCenter
                        size: "m"
                        widthMode: "wide"
                        variant: "filled"
                        round: false
                        // Shows what the device does; clicking only sends the command.
                        checked: !transport.manualPhoto && win.service.mediaPlaying
                        iconFilled: false
                        radius: Theme.buttonRadius(width, height, buttonSize, pressed, checked)
                        iconName: transport.loading ? "" : transport.manualPhoto ? "skip_next" : checked ? "pause" : "play_arrow"
                        enabled: !transport.loading && (!transport.manualPhoto || win.service.sessionIndex < win.service.sessionQueue.length - 1)
                        Accessible.name: transport.manualPhoto ? I18n.trFor("cast", "Next") : checked ? I18n.trFor("cast", "Pause") : I18n.trFor("cast", "Play")
                        onClicked: win.service.togglePlay()

                        DLoadingIndicator {
                            anchors.centerIn: parent
                            visible: transport.loading
                            size: Theme.iconSize
                        }
                    }

                    DIconButton {
                        visible: transport.active && !transport.manualPhoto
                        anchors.verticalCenter: parent.verticalCenter
                        iconName: "skip_next"
                        enabled: win.service.sessionIndex < win.service.sessionQueue.length - 1
                        Accessible.name: I18n.trFor("cast", "Next")
                        onClicked: win.service.mediaCommand("next")
                    }

                    Item {
                        visible: transport.active
                        width: Theme.spacingS
                        height: 1
                    }

                    Column {
                        id: countdownColumn
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width - x
                        spacing: Theme.spacingXS
                        visible: transport.active && !win.service.hasTimeline

                        readonly property real countdown: win.service.countdownAt(win.now)

                        StyledRect {
                            visible: win.service.preparing || countdownColumn.countdown >= 0
                            width: parent.width
                            height: Theme.spacingXS
                            radius: height / 2
                            color: Theme.secondaryContainer

                            StyledRect {
                                height: parent.height
                                radius: parent.radius
                                color: Theme.primary
                                width: {
                                    if (!parent.visible)
                                        return 0;
                                    if (win.service.preparing)
                                        return parent.width * win.service.prepProgress;
                                    const interval = win.service.session?.interval ?? 0;
                                    return interval > 0 ? parent.width * (1 - countdownColumn.countdown / interval) : 0;
                                }
                            }
                        }

                        Item {
                            width: parent.width
                            height: Theme.fontSizeSmall + Theme.spacingXS

                            StyledText {
                                text: {
                                    if (win.service.preparing)
                                        return I18n.trFor("cast", "Preparing %1... %2%").arg(win.service.currentTitle).arg(Math.round(win.service.prepProgress * 100));
                                    if (countdownColumn.countdown >= 0)
                                        return I18n.trFor("cast", "Next photo in %1 s").arg(Math.ceil(countdownColumn.countdown));
                                    if (win.service.slideshowManual)
                                        return I18n.trFor("cast", "Timer off");
                                    // Linked photos have no countdown.
                                    return win.service.mediaPlaying || win.service.mediaLoading ? "" : I18n.trFor("cast", "Paused");
                                }
                                font.pixelSize: Theme.fontSizeSmall
                                color: Theme.surfaceVariantText
                            }

                            StyledText {
                                anchors.right: parent.right
                                text: (win.service.sessionIndex + 1) + " / " + win.service.sessionQueue.length
                                font.pixelSize: Theme.fontSizeSmall
                                color: Theme.surfaceVariantText
                            }
                        }
                    }

                    Row {
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width - x
                        spacing: Theme.spacingXS
                        visible: win.service.hasTimeline && transport.active

                        DActionButton {
                            anchors.verticalCenter: parent.verticalCenter
                            iconName: "replay_10"
                            Accessible.name: I18n.trFor("cast", "Back 10 seconds")
                            onClicked: win.service.skip(-10)
                        }

                        Column {
                            anchors.verticalCenter: parent.verticalCenter
                            width: parent.width - (Theme.buttonHeightXS + parent.spacing) * (subtitleButton.visible ? 3 : 2)

                            DSlider {
                                width: parent.width
                                minimum: 0
                                maximum: Math.max(1, Math.round(win.service.session?.duration ?? 1))
                                Binding on value {
                                    value: Math.round(win.service.positionAt(win.now))
                                    restoreMode: Binding.RestoreNone
                                }
                                showValue: false
                                onSliderDragFinished: finalValue => win.service.mediaCommand("seek", {
                                        "position": finalValue
                                    })
                            }

                            StyledText {
                                width: parent.width
                                text: win.service.clock(win.service.positionAt(win.now)) + " / " + win.service.clock(win.service.session?.duration ?? 0) + ""
                                elide: Text.ElideRight
                                font.pixelSize: Theme.fontSizeSmall
                                color: Theme.surfaceVariantText
                            }
                        }

                        DActionButton {
                            anchors.verticalCenter: parent.verticalCenter
                            iconName: "forward_10"
                            Accessible.name: I18n.trFor("cast", "Forward 10 seconds")
                            onClicked: win.service.skip(10)
                        }

                        DActionButton {
                            id: subtitleButton
                            anchors.verticalCenter: parent.verticalCenter
                            visible: win.service.session?.subtitles ?? false
                            iconName: (win.service.session?.subtitlesOn ?? false) ? "subtitles" : "subtitles_off"
                            Accessible.name: I18n.trFor("cast", "Subtitles")
                            onClicked: win.service.mediaCommand("subtitles", {
                                "on": !(win.service.session?.subtitlesOn ?? false)
                            })
                        }
                    }
                }

                // Filmstrip: cast badge on what the device shows, a bolt on what's cached,
                // a ring while preparing. It keeps what the device shows in view.
                DListView {
                    id: strip

                    readonly property real pitch: Math.round(height * 1.4) + spacing

                    function follow() {
                        if (!stripReorder.dragging && currentIndex >= 0)
                            positionViewAtIndex(currentIndex, ListView.Contain);
                    }

                    x: Theme.windowInset
                    y: transport.y + transport.height + Theme.spacingM
                    width: parent.width - Theme.windowInset * 2
                    height: Math.round(Theme.fontSizeMedium * 5)
                    orientation: ListView.Horizontal
                    spacing: Theme.spacingS
                    clip: true
                    model: win.gridMode ? [] : win.items
                    currentIndex: win.selected
                    onCurrentIndexChanged: follow()
                    onCountChanged: Qt.callLater(follow)
                    onVisibleChanged: Qt.callLater(follow)

                    delegate: Thumb {
                        id: tile
                        required property var modelData
                        required property int index

                        readonly property var entry: win.entryFor(modelData)

                        service: win.service
                        path: modelData.path
                        kind: modelData.kind
                        missing: modelData.missing
                        width: strip.pitch - strip.spacing
                        height: strip.height
                        opacity: stripReorder.from === index ? 0.4 : 1
                        radius: Theme.cornerRadiusM
                        border.width: index === win.deviceIndex || index === win.selected ? Theme.focusRingWidth : 0
                        border.color: index === win.deviceIndex ? Theme.primary : Theme.surfaceText

                        StyledRect {
                            visible: tile.index === win.deviceIndex || tile.entry?.status === "ready"
                            x: Theme.spacingXS
                            y: Theme.spacingXS
                            width: Theme.iconSizeSmall + Theme.spacingXS
                            height: width
                            radius: width / 2
                            color: Theme.surfaceContainer

                            DIcon {
                                anchors.centerIn: parent
                                name: tile.index === win.deviceIndex ? "cast" : "bolt"
                                filled: true
                                size: Theme.iconSizeSmall - Theme.spacingXXS
                                color: tile.index === win.deviceIndex ? Theme.primary : Theme.success
                            }
                        }

                        DIcon {
                            visible: (tile.kind === "video" || tile.kind === "audio") && !tile.missing
                            anchors.right: parent.right
                            anchors.bottom: parent.bottom
                            anchors.margins: Theme.spacingXS
                            name: tile.kind === "audio" ? "music_note" : "movie"
                            size: Theme.iconSizeSmall
                            color: Theme.surfaceText
                        }

                        StyledRect {
                            visible: tile.entry?.status === "failed"
                            anchors.fill: parent
                            radius: parent.radius
                            color: Theme.withAlpha(Theme.errorContainer, Theme.tonalTintAlpha)

                            DIcon {
                                anchors.centerIn: parent
                                name: "error"
                                filled: true
                                size: Theme.iconSize
                                color: Theme.error
                            }
                        }

                        DRingGauge {
                            visible: tile.entry?.status === "preparing"
                            anchors.centerIn: parent
                            width: Theme.iconSize
                            height: width
                            strokeWidth: Theme.spacingXXS * 2
                            value: tile.entry?.progress ?? 0
                            animated: false
                        }
                    }
                }

                ReorderArea {
                    id: stripReorder

                    anchors.fill: strip
                    view: strip
                    horizontal: true
                    slotAt: (x, y) => Math.max(0, Math.min(strip.count, Math.round(x / strip.pitch)))
                    onChosen: index => win.choose(index)
                    onMoved: (from, to) => win.service.moveItem(from, to)
                    onMenuRequested: (index, x, y) => stripMenu.openFor(index, x, y)

                    ItemMenu {
                        id: stripMenu
                        player: win
                    }

                    StyledRect {
                        visible: stripReorder.dragging && stripReorder.to >= 0
                        x: stripReorder.to * strip.pitch - strip.spacing / 2 - width / 2 - strip.contentX
                        width: Theme.focusRingWidth * 2
                        height: parent.height
                        radius: width / 2
                        color: Theme.primary
                    }

                    Thumb {
                        readonly property var item: win.items[stripReorder.from] ?? null

                        visible: stripReorder.dragging
                        service: win.service
                        path: item?.path ?? ""
                        kind: item?.kind ?? ""
                        missing: item?.missing ?? false
                        x: stripReorder.pointer.x - width / 2
                        width: strip.pitch - strip.spacing
                        height: strip.height
                        radius: Theme.cornerRadiusM
                        opacity: 0.8
                    }
                }
            }
        }
    }
}
