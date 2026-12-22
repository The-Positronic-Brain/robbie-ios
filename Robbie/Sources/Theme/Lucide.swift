import SwiftUI

/**
 The icons, as template SVGs in the asset catalog. They are Lucide (https://lucide.dev), ISC
 licence, Copyright (c) Lucide Contributors; portions Copyright (c) 2013-2022 Cole Bemis
 (Feather, MIT).
 */
enum Lucide: String, CaseIterable {
    case audioLines = "lucide-audio-lines"
    case ban = "lucide-ban"
    case bell = "lucide-bell"
    case bookOpen = "lucide-book-open"
    case bot = "lucide-bot"
    case building2 = "lucide-building-2"
    case check = "lucide-check"
    case chevronRight = "lucide-chevron-right"
    case circleCheck = "lucide-circle-check"
    case circleDot = "lucide-circle-dot"
    case circlePause = "lucide-circle-pause"
    case clock = "lucide-clock"
    case cloudUpload = "lucide-cloud-upload"
    case fileText = "lucide-file-text"
    case fileX = "lucide-file-x"
    case flag = "lucide-flag"
    case folderKanban = "lucide-folder-kanban"
    case history = "lucide-history"
    case listTree = "lucide-list-tree"
    case lock = "lucide-lock"
    case mapPin = "lucide-map-pin"
    case maximize = "lucide-maximize"
    case messageCircleQuestion = "lucide-message-circle-question"
    case mic = "lucide-mic"
    case penLine = "lucide-pen-line"
    case plus = "lucide-plus"
    case quote = "lucide-quote"
    case search = "lucide-search"
    case send = "lucide-send"
    case settings2 = "lucide-settings-2"
    case share2 = "lucide-share-2"
    case swords = "lucide-swords"
    case tag = "lucide-tag"
    case triangleAlert = "lucide-triangle-alert"
    case user = "lucide-user"
    case users = "lucide-users"
    case x = "lucide-x"
    case zoomIn = "lucide-zoom-in"
    case zoomOut = "lucide-zoom-out"

    var image: Image { Image(rawValue).renderingMode(.template) }
}

/// A decorative icon, growing with the text around it. Its colour is the foreground style.
struct LucideIcon: View {
    private let icon: Lucide
    private let size: CGFloat
    @ScaledMetric var unit: CGFloat = 1

    init(_ icon: Lucide, size: CGFloat = 22) {
        self.icon = icon
        self.size = size
    }

    var body: some View {
        icon.image
            .resizable()
            .scaledToFit()
            .frame(width: size * unit, height: size * unit)
            .accessibilityHidden(true)
    }
}
