// The persistent shell installs the workspace material once per native
// surface. SheetFocus parks the keyboard for a modal sheet and restores it
// on dismissal, even when the navigator and conversation are both hidden.

import SwiftCrossUI
#if canImport(Gtk)
import CGtk
#endif

extension View {
    /// Reports the shell's window and whether a modal sheet is over it.
    /// A no-op off GTK, where a sheet is a native window of its own.
    @ViewBuilder
    func shellFocusHook(sheetOpen: Bool, reduceMotion: Bool = false) -> some View {
        #if canImport(Gtk)
            self.inspectWindow { window in
                // Scope native control styling even when desktop glass is unavailable.
                if gtk_widget_has_css_class(window.widgetPointer, "pangrupa-workspace") == 0 {
                    gtk_widget_add_css_class(window.widgetPointer, "pangrupa-workspace")
                    if reduceMotion {
                        gtk_widget_add_css_class(window.widgetPointer, "pangrupa-reduced-motion")
                    }
                }
                WorkspaceGlass.install(window: window.widgetPointer)
                SheetFocus.sync(window: window.widgetPointer, sheetOpen: sheetOpen)
            }
        #else
            self
        #endif
    }
}
