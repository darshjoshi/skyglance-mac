import OverheadKit
import PointCloud
import SwiftUI

/// The card that drops from the menu bar icon when something is worth looking
/// up for.
///
/// Points of light gather into the aircraft and turn. If a photograph of the
/// real one is found, it fades in over them a few seconds later; if none is,
/// the points keep turning, so the card never shows an empty frame.
///
/// Ordered by what is useful in the minute the aircraft is overhead: where to
/// look first, what it is second.
struct FlightPopupView: View {
    @ObservedObject var presenter: FlightPopupPresenter

    var body: some View {
        Group {
            if let content = presenter.content {
                FlightCard(content: content, isHovered: $presenter.isHovered) { presenter.openMainPanel() }
                    // A new showing starts the arrival again, even for the same aircraft.
                    .id(presenter.showingID)
                    .opacity(presenter.isRevealed ? 1 : 0)
                    // Anchored at the top so it reads as dropping from the menu
                    // bar. Skipped under Reduce Motion.
                    .scaleEffect(presenter.isRevealed || presenter.prefersReducedMotion ? 1 : 0.90, anchor: .top)
                    .offset(y: presenter.isRevealed || presenter.prefersReducedMotion ? 0 : -10)
            }
        }
        .frame(width: FlightPopupPresenter.size.width, height: FlightPopupPresenter.size.height, alignment: .top)
    }
}

struct FlightCard: View {
    let content: FlightPopupContent
    @Binding var isHovered: Bool
    var onOpen: () -> Void

    static let width: CGFloat = 356
    static let skyHeight: CGFloat = 204
    static let photoSize = CGSize(width: 240, height: 135)
    /// How long the points have the card to themselves before a photo may cover them.
    static let photoDelay: Duration = .milliseconds(2_900)

    private static let stars = CloudShapes.stars(count: 4_200, seed: 11)
    private static let airliner = CloudShapes.airliner(count: 4_200)
    private static let helicopter = CloudShapes.helicopter(count: 4_200)
    private static let highWing = CloudShapes.lightPlane(count: 4_200)
    private static let lowWing = CloudShapes.lightPlane(count: 4_200, lowWing: true)
    private static let businessJet = CloudShapes.businessJet(count: 4_200)

    private var model: CloudShape {
        if let own = Hangar.shape(content.airframe, count: 4_200) { return own }
        if content.isRotorcraft { return Self.helicopter }
        switch content.build {
        case .rotorcraft: return Self.helicopter
        case .highWingPlane: return Self.highWing
        case .lowWingPlane: return Self.lowWing
        case .businessJet: return Self.businessJet
        case .airliner: return Self.airliner
        }
    }

    /// The points have gathered into the aircraft.
    @State private var hasFormed = false
    /// The points have had their time, so a photo may show.
    @State private var photoMayShow = false
    @State private var photoLoaded = false

    private var theme: SkyTheme { content.isNight ? .night : .day }
    private var showsPhoto: Bool { photoMayShow && photoLoaded }

    var body: some View {
        let theme = self.theme
        VStack(alignment: .leading, spacing: 0) {
            sky(theme)
            words(theme)
        }
        .frame(width: Self.width)
        .background(theme.ground)
        .foregroundStyle(theme.ink)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.10), lineWidth: 0.5))
        .environment(\.colorScheme, content.isNight ? .dark : .light)
        .contentShape(Rectangle())
        .onTapGesture(perform: onOpen)
        .onHover { isHovered = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([content.headline, content.name, content.sub, content.tag].compactMap { $0 }.joined(separator: ". "))
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Opens the SkyGlance window")
        .task {
            hasFormed = true
            try? await Task.sleep(for: Self.photoDelay)
            withAnimation(.easeInOut(duration: 0.9)) { photoMayShow = true }
        }
    }

    private func sky(_ theme: SkyTheme) -> some View {
        ZStack {
            theme.skyGradient
            PointCloudView(shape: !hasFormed || showsPhoto ? Self.stars
                               : model,
                           colours: theme.modelColours, spin: 0.42, tilt: 0.42, travelTime: 1.5, pointSize: 2)
                // Behind a photo the points are scenery, and step back.
                .opacity(showsPhoto ? 0.4 : 1)
            if let address = content.photoURL, let url = URL(string: address) {
                AsyncImage(url: url) { phase in
                    if case .success(let image) = phase {
                        image.resizable().aspectRatio(contentMode: .fill)
                            .onAppear { withAnimation(.easeInOut(duration: 0.9)) { photoLoaded = true } }
                    } else {
                        Color.clear
                    }
                }
                .frame(width: Self.photoSize.width, height: Self.photoSize.height)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .shadow(color: Color(hex: 0x091428).opacity(0.35), radius: 10, y: 6)
                .opacity(showsPhoto ? 1 : 0)
                .accessibilityHidden(true)
            }
        }
        .frame(width: Self.width, height: Self.skyHeight)
        .clipped()
    }

    private func words(_ theme: SkyTheme) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(content.headline)
                .font(SkyFont.headline(29))
                .lineLimit(1).minimumScaleFactor(0.7)
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    // The registration is the first thing to go when the name is long.
                    ViewThatFits(in: .horizontal) {
                        Text(content.name).lineLimit(1).fixedSize()
                        Text(content.nameWithoutRegistration).lineLimit(1).fixedSize()
                        Text(content.nameWithoutRegistration).lineLimit(1)
                    }
                    .font(SkyFont.text(15, weight: .semibold))
                    Text(content.sub).font(SkyFont.text(13)).foregroundStyle(theme.mute).lineLimit(1)
                }
                Spacer(minLength: 0)
                if let tag = content.tag {
                    Text(tag)
                        .font(SkyFont.text(12, weight: .semibold))
                        .foregroundStyle(Color(hex: 0x0F1E33))
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(SkyTheme.amber, in: RoundedRectangle(cornerRadius: 6))
                        .fixedSize()
                }
            }
            .padding(.top, 8)
            if showsPhoto, let credit = content.photoCredit {
                Text(credit).font(SkyFont.text(11)).foregroundStyle(theme.mute).lineLimit(1)
                    .padding(.top, 7)
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 12)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
