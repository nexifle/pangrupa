// Pangrupa — the shell tells `SheetFocus` about its window on every commit.
//
// `SheetFocus` parks the keyboard when a modal sheet opens and hands it back
// when the sheet closes. The chat column reports the same thing through
// `attachGestures(modal:)`, but the chat column is not always on screen: the
// narrow tabbed layout drops it when the Model tab is selected, and Settings
// can still be opened from the rail's gear there. The shell is always in the
// tree, so it reports too; `SheetFocusState.sync` is idempotent, so two call
// sites reporting the same answer move nothing twice.

import SwiftCrossUI

extension View {
    /// Reports the shell's window and whether a modal sheet is over it.
    /// A no-op off GTK, where a sheet is a native window of its own.
    @ViewBuilder
    func shellFocusHook(sheetOpen: Bool) -> some View {
        #if canImport(Gtk)
            self.inspectWindow { window in
                SheetFocus.sync(window: window.widgetPointer, sheetOpen: sheetOpen)
            }
        #else
            self
        #endif
    }
}
