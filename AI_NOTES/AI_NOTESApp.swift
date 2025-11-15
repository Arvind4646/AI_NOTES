//
//  AI_NOTESApp.swift
//  AI_NOTES
//
//  Created by Arvind Rawat on 14/11/25.
//

import SwiftUI

@main
struct AI_NOTESApp: App {
    var body: some Scene {
        WindowGroup {
            NotesListView()
                .modelContainer(for: [Note.self, Tag.self, NoteVersion.self])
        }
    }
}
