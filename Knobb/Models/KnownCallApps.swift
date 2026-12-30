import Foundation

/// How sure Knobb is that an app is on a call. macOS has no public way to ask, so this is a guess from
/// the bundle ID and whether the app has the microphone open.
enum CallLikelihood {
    /// Not using the microphone, or an app whose microphone use is never a call (a DAW, a screen recorder).
    case notCall
    /// Using the microphone, but it could be something else: a browser tab, dictation, an app not listed here.
    case likely
    /// A known call app using the microphone, or the FaceTime daemon.
    case certain
}

/// Bundle IDs Knobb recognises when deciding whether an app is on a call.
///
/// Entries marked "unverified" are believed correct but haven't been checked against an installed copy.
/// A wrong ID does no harm (it simply never matches); that app falls back to `likely`.
/// To check one: `mdls -name kMDItemCFBundleIdentifier /Applications/App.app`.
enum KnownCallApps {
    enum Kind {
        case callApp
        case browser
        case notCall
        case unknown
    }

    static func kind(of bundleID: String) -> Kind {
        if callApps.contains(bundleID) { return .callApp }
        if browsers.contains(bundleID) { return .browser }
        if notCallApps.contains(bundleID) { return .notCall }
        return .unknown
    }

    /// Apps whose main use of the microphone is calls.
    static let callApps: Set<String> = [
        // Video meetings
        "us.zoom.xos",                       // Zoom
        "com.microsoft.teams2",              // Microsoft Teams (new)
        "com.microsoft.teams",               // Microsoft Teams (classic)
        "Cisco-Systems.Spark",               // Webex
        "com.webex.meetingmanager",          // Webex Meetings
        "com.logmein.GoToMeeting",           // GoTo Meeting (unverified)
        "com.amazon.Amazon-Chime",           // Amazon Chime (unverified)
        "org.jitsi.jitsi-meet",              // Jitsi Meet (unverified)
        "com.tencent.meeting",               // Tencent Meeting / VooV (unverified)

        // Messaging and voice chat
        "com.apple.FaceTime",                // FaceTime
        "com.tinyspeck.slackmacgap",         // Slack
        "com.hnc.Discord",                   // Discord
        "com.hnc.DiscordPTB",                // Discord PTB
        "com.hnc.DiscordCanary",             // Discord Canary
        "net.whatsapp.WhatsApp",             // WhatsApp (native)
        "desktop.WhatsApp",                  // WhatsApp (older desktop app, unverified)
        "com.skype.skype",                   // Skype
        "ru.keepcoder.Telegram",             // Telegram (Mac app)
        "com.tdesktop.Telegram",             // Telegram Desktop
        "org.whispersystems.signal-desktop", // Signal
        "com.viber.osx",                     // Viber (unverified)
        "jp.naver.line.mac",                 // LINE (unverified)
        "com.tencent.xinWeChat",             // WeChat
        "im.riot.app",                       // Element (unverified)
        "com.facebook.archon",               // Messenger (unverified)
        "com.facebook.archon.developerID",   // Messenger, direct download (unverified)
        "com.teamspeak.TeamSpeak3",          // TeamSpeak 3 (unverified)
    ]

    /// Browsers. Google Meet, Teams on the web and many other calls run in one, but so do websites that
    /// use the microphone for other things, so a browser is only ever `likely`.
    static let browsers: Set<String> = [
        "com.apple.Safari",
        "com.google.Chrome",
        "com.google.Chrome.canary",
        "org.mozilla.firefox",
        "com.microsoft.edgemac",
        "company.thebrowser.Browser",        // Arc
        "com.brave.Browser",
        "com.operasoftware.Opera",
        "com.vivaldi.Vivaldi",
        "org.chromium.Chromium",
    ]

    /// Apps that record or monitor the microphone without being on a call: music, podcast and
    /// screen recording. macOS doesn't lower other audio for these.
    static let notCallApps: Set<String> = [
        "com.apple.logic10",                 // Logic Pro
        "com.apple.garageband10",            // GarageBand
        "com.apple.FinalCut",                // Final Cut Pro
        "com.apple.QuickTimePlayerX",        // QuickTime Player (recording)
        "com.apple.VoiceMemos",              // Voice Memos
        "com.ableton.live",                  // Ableton Live
        "com.cockos.reaper",                 // REAPER
        "com.avid.ProTools",                 // Pro Tools (unverified)
        "com.bitwig.BitwigStudio",           // Bitwig Studio (unverified)
        "org.audacityteam.audacity",         // Audacity
        "com.obsproject.obs-studio",         // OBS
        "com.loom.desktop",                  // Loom
        "pl.maketheweb.cleanshotx",          // CleanShot X
    ]
}
