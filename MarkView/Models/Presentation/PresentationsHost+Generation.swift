import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// What the Presentations tool generates (interactive-project-presentation, REQ-001, REQ-003, REQ-005): a new presentation with its
/// overview, the deck of a topic, and a new version of a deck. Each runs in the background as a task of the host; a deck reaches
/// the presentation and the disk only when the whole of it came back.
extension PresentationsHost {
    // MARK: A new presentation

    /// Starts a new presentation: its overview is generated, and the presentation is added to the list when the overview is
    /// complete. The saved presentations are not touched.
    func createPresentation() {
        guard let root, creating == nil else { return }
        let id = UUID().uuidString.lowercased()
        let creation = Creating(id: id, name: Self.defaultName(existing: presentations.map(\.name)))
        begin(creation)
        bag.store(Task { [weak self, generation, aiProject] in
            do {
                let made = try await generation.generate(root: root, aiProject: aiProject, topic: nil, knownTopics: [], deckID: "overview")
                try Task.checkCancellation()
                guard let self, self.creating == creation, self.root == root else { return }
                let presentation = Presentation(id: id, name: creation.name, createdAt: Date(), overview: made.deck)
                self.replace(presentation)
                self.save(presentation, media: made.media)
                self.setPath([ReaderStep(deckID: presentation.overviewID)], of: id)
                self.markAdded(id)
                self.endCreation(showing: id)
            } catch {
                guard let self, self.creating == creation else { return }
                if !Self.isCancellation(error) {
                    self.problem = "The presentation was not created: \(error.localizedDescription) Nothing was saved."
                }
                self.endCreation(showing: nil)
            }
        }, for: "create")
    }

    /// Stops the overview being generated; nothing was saved and no presentation is added.
    func cancelCreation() {
        guard creating != nil else { return }
        bag.cancel(key: "create")
        endCreation(showing: nil)
    }

    // MARK: A topic

    /// Asks for the deck of `topic` in the presentation being read, from the slide on screen. Returns at once: the deck is
    /// generated in the background and the reader stays where they are. A topic that has a deck, or is being generated, starts
    /// nothing.
    func request(_ text: String) {
        guard let root, let presentation = open, let topic = PresentationTopics.requestable(text) else { return }
        let id = presentation.id
        let key = PresentationTopics.key(topic)
        guard presentation.deck(forTopic: topic) == nil, requests[id]?[key] == nil else { return }
        guard requests.values.reduce(0, { $0 + $1.count }) < Self.topicLimit else {
            problem = "\(Self.topicLimit) topics are being generated. Ask for “\(topic)” when one of them is ready."
            return
        }
        let step = path(of: presentation).last
        let from = step.flatMap { presentation.deck($0.deckID) }
        let request = TopicRequest(topic: topic, deckTitle: from?.title ?? presentation.name, slide: (step?.slide ?? 0) + 1)
        setFailure(nil, key: key, in: id)
        setRequest(request, key: key, in: id)
        let known = presentation.decks.compactMap(\.topic)
        let deckID = "deck-" + UUID().uuidString.lowercased().prefix(8)
        bag.store(Task { [weak self, generation, aiProject] in
            do {
                let made = try await generation.generate(root: root, aiProject: aiProject, topic: topic, knownTopics: known,
                                                         deckID: String(deckID))
                try Task.checkCancellation()
                guard let self, self.requests[id]?[key] == request, self.root == root else { return }
                self.setRequest(nil, key: key, in: id)
                guard var presentation = self.presentation(id), presentation.add(made.deck) else { return }
                self.replace(presentation)
                self.save(presentation, media: made.media)
            } catch {
                guard let self, self.requests[id]?[key] == request else { return }
                self.setRequest(nil, key: key, in: id)
                if !Self.isCancellation(error) { self.setFailure(error.localizedDescription, key: key, in: id) }
            }
        }, for: Self.topicTask(id, key))
    }

    /// Stops the generation of a topic: nothing is saved, and the topic can be asked for again.
    func cancelRequest(_ topic: String, in id: String) {
        let key = PresentationTopics.key(topic)
        guard requests[id]?[key] != nil else { return }
        bag.cancel(key: Self.topicTask(id, key))
        setRequest(nil, key: key, in: id)
    }

    // MARK: A new version of a deck

    /// Generates a deck of the open presentation again. The saved version stays until the new one is complete; then the decks
    /// opened from it are attached to the new slides by topic, and the ones it no longer mentions become unattached (DEC-006).
    func regenerate(_ deckID: String) {
        guard let root, let presentation = open, let old = presentation.deck(deckID),
              regenerating[presentation.id]?[deckID] == nil else { return }
        let id = presentation.id
        // A run stopped and started again leaves the stopped task unwinding: only the run that is current may end it.
        let run = UUID()
        setRegenerating(run, deck: deckID, in: id)
        dismissRegenerationResult(of: id)
        let known = presentation.decks.filter { $0.id != deckID }.compactMap(\.topic)
        bag.store(Task { [weak self, generation, aiProject] in
            do {
                let made = try await generation.generate(root: root, aiProject: aiProject, topic: old.topic, knownTopics: known,
                                                         deckID: deckID)
                try Task.checkCancellation()
                guard let self, self.regenerating[id]?[deckID] == run, self.root == root else { return }
                self.setRegenerating(nil, deck: deckID, in: id)
                guard let before = self.presentation(id) else { return }
                var after = before
                guard after.regenerate(deckID, with: made.deck) else { return }
                let unused = (before.deck(deckID)?.slides ?? []).compactMap { $0.visual?.file }
                self.replace(after)
                self.save(after, media: made.media, unused: unused)
                self.setPath(ReaderPath.restored(self.paths[id] ?? [], in: after), of: id)
                self.setRegenerated(RegenerationResult(deckTitle: made.deck.title, slides: made.deck.slides.count,
                                                       change: PresentationReattachment(deckID: deckID, before: before, after: after)),
                                    in: id)
                self.markFresh(deckID, in: id)
            } catch {
                guard let self, self.regenerating[id]?[deckID] == run else { return }
                self.setRegenerating(nil, deck: deckID, in: id)
                if !Self.isCancellation(error) {
                    self.problem = "“\(old.title)” was not regenerated: \(error.localizedDescription) The saved version is unchanged."
                }
            }
        }, for: Self.regenerationTask(id, deckID))
    }

    /// Stops a regeneration: the saved version stays as it is.
    func cancelRegeneration(_ deckID: String, in id: String) {
        guard regenerating[id]?[deckID] != nil else { return }
        bag.cancel(key: Self.regenerationTask(id, deckID))
        setRegenerating(nil, deck: deckID, in: id)
    }

    private static func isCancellation(_ error: Error) -> Bool {
        error is CancellationError || Task.isCancelled
    }
}
