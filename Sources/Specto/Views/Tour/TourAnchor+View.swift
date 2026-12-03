import SwiftUI

// MARK: - Tour anchors

extension View {
    /// Marks the control a step of the Specto tour points at: the step shows
    /// in a popover on it when its turn comes (ADR-0067).
    /// `isEnabled` leaves out a copy of the control the tour doesn't point
    /// at, such as the player bar in a video's own window.
    func tourAnchor(_ anchor: TourAnchor, arrowEdge: Edge = .bottom, isEnabled: Bool = true) -> some View {
        self.modifier(TourAnchorModifier(anchor: anchor, arrowEdge: arrowEdge, isEnabled: isEnabled))
    }
}

// MARK: - TourAnchorModifier

private struct TourAnchorModifier: ViewModifier {
    let anchor: TourAnchor
    let arrowEdge: Edge
    let isEnabled: Bool

    @State private var tour = AppTour.shared
    /// The step this control's popover last showed, kept while it closes so
    /// its card doesn't empty out or turn into the next step's.
    @State private var shownEntry: TourEntry?

    func body(content: Content) -> some View {
        if self.isEnabled {
            self.anchored(content)
        } else {
            content
        }
    }

    private func anchored(_ content: Content) -> some View {
        content
            .onAppear { self.tour.mount(self.anchor) }
            .onDisappear { self.tour.unmount(self.anchor) }
            .onChange(of: self.tour.presented) { _, presented in
                if let presented, presented.anchor == self.anchor {
                    self.shownEntry = presented
                }
            }
            .popover(isPresented: self.isPresented, arrowEdge: self.arrowEdge) {
                if let entry = self.entry, let step = self.tour.step(for: entry) {
                    TourStepCard(step: step, entry: entry, tour: self.tour)
                }
            }
    }

    /// This control's step: the one up, or while the popover closes, the one
    /// it showed.
    private var entry: TourEntry? {
        if let presented = self.tour.presented, presented.anchor == self.anchor {
            return presented
        }
        return self.shownEntry
    }

    private var isPresented: Binding<Bool> {
        Binding {
            self.tour.presented?.anchor == self.anchor
        } set: { isPresented in
            if !isPresented {
                self.tour.popoverDidClose(for: self.anchor)
            }
        }
    }
}

// MARK: - TourStepCard

/// A step's popover: a symbol, what the control does, its shortcut, and the
/// buttons to go on or to stop the tour.
struct TourStepCard: View {
    let step: TourStep
    let entry: TourEntry
    let tour: AppTour

    @State private var bounce = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: self.step.symbol)
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundStyle(.white)
                    .symbolEffect(.bounce, value: self.bounce)
                    .frame(width: 42, height: 42)
                    .background(.tint, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 4) {
                    if let changedIn = self.entry.changedIn {
                        Text(String(localized: "New in \(changedIn.shortDescription)"))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tint)
                    }
                    Text(self.step.title)
                        .font(.headline)
                    Text(self.step.message)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if let shortcutTitle = self.step.shortcutTitle, !self.step.shortcut.isEmpty {
                HStack(spacing: 6) {
                    Text(shortcutTitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    ForEach(Array(self.step.shortcut.enumerated()), id: \.offset) { _, key in
                        TourKeyCap(key: key)
                    }
                }
                .padding(.leading, 54)
                .accessibilityElement(children: .combine)
            }

            HStack(spacing: 10) {
                if self.remaining > 1 {
                    Button(String(localized: "Skip Tour")) {
                        self.tour.skip()
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .keyboardShortcut(.cancelAction)
                }
                Spacer(minLength: 0)
                if let progress = self.progress {
                    Text(progress)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .monospacedDigit()
                }
                Button(self.primaryTitle) {
                    self.tour.advance()
                }
                .compatGlassProminentButton()
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 330)
        .task {
            // A beat after the popover opens, so the bounce is seen.
            try? await Task.sleep(for: .milliseconds(150))
            self.bounce.toggle()
        }
    }

    /// Steps left with their controls on screen, this one included.
    private var remaining: Int {
        max(1, self.tour.remainingOnScreen)
    }

    private var progress: String? {
        let total = self.tour.shownInRun + self.remaining
        guard total > 1 else { return nil }
        return String(localized: "\(self.tour.shownInRun + 1) of \(total)")
    }

    private var primaryTitle: String {
        if self.remaining > 1 {
            return String(localized: "Next")
        }
        return self.tour.shownInRun > 0 ? String(localized: "Done") : String(localized: "Got It")
    }
}

// MARK: - TourKeyCap

/// One key of a shortcut, drawn as a key cap.
private struct TourKeyCap: View {
    let key: String

    var body: some View {
        Text(self.key)
            .font(.system(.caption, design: .rounded).weight(.semibold))
            .foregroundStyle(.primary)
            .padding(.horizontal, 6)
            .frame(minWidth: 22, minHeight: 20)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(.separator, lineWidth: 0.5)
            }
    }
}

// MARK: - WhatsNew.Version

extension WhatsNew.Version {
    /// "1.5" for 1.5.0, "1.5.2" otherwise: how a release is named in the tour.
    var shortDescription: String {
        self.patch == 0 ? "\(self.major).\(self.minor)" : self.description
    }
}
