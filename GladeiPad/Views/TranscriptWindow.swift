import GladeStore
import SwiftUI

/// A window (scene) with one transcript, opened from the sidebar's context
/// menu (Open in New Window) or File > Open Transcript in New Window, so
/// several interviews can be coded side by side in Split View or Stage
/// Manager. It has its own selection, popover, and inspector; edits show up
/// in every window.
struct TranscriptWindow: View {
    static let sceneID = "transcript"

    @Environment(AppModel.self) private var app
    let id: TranscriptWindowID
    @State private var model: WorkspaceModel?
    @SceneStorage("inspectorShown") private var inspectorShown = false
    @SceneStorage("inspectorPanel") private var inspectorPanel = InspectorTab.selection.rawValue

    var body: some View {
        Group {
            if let model {
                TranscriptWindowContent().environment(model)
            } else if app.coderID == nil {
                ProgressView("Loading…")
            } else {
                ContentUnavailableView(
                    "Transcript Not Found", systemImage: "doc.questionmark",
                    description: Text("It may have been deleted on \(DeviceNoun.this) or by a collaborator."))
            }
        }
        .task(id: app.coderID) {
            guard model == nil, app.coderID != nil else { return }
            let moc = app.controller.viewContext
            guard let p = moc.fetchByID(Project.self, id.project), let t = moc.fetchByID(Transcript.self, id.transcript)
            else { return }
            let m = WorkspaceModel(app: app, project: p, transcript: t)
            m.showInspector = inspectorShown
            m.inspectorTab = InspectorTab(rawValue: inspectorPanel) ?? .selection
            model = m
        }
        .onChange(of: model?.showInspector) { _, v in if let v { inspectorShown = v } }
        .onChange(of: model?.inspectorTab) { _, v in if let v { inspectorPanel = v.rawValue } }
    }
}

struct TranscriptWindowContent: View {
    @Environment(WorkspaceModel.self) private var model
    @State private var showSettings = false

    var body: some View {
        NavigationStack {
            TranscriptDetail()
        }
        .projectTint(model.project, app: model.app)
        .modifier(WorkspaceChrome())
        .modifier(GladeSettingsSheet(isPresented: $showSettings))
        .focusedSceneValue(\.gladeSettings, $showSettings)
        .onDisappear {
            // Closing the window stops its recording (the player is shared).
            if let t = model.transcript, model.isFollowing(t) { model.app.player.pauseTranscript() }
        }
    }
}
