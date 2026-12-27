import QtQuick
import "../../../config"
import "../../../services"

// Thin lazy-loaded inline drawer router — only the active drawer is instantiated in RAM.
Item {
    id: panel

    required property var controller
    required property var session
    required property bool isSessionLive
    required property string activeModelLabel
    required property bool slashMenuOpen
    required property var slashItems
    required property int slashSelectedIndex
    required property bool fileMenuOpen
    required property string fileQuery
    required property int fileSelectedIndex
    required property string activePopover

    property int rewindInitialTurnIndex: -1
    property string adminInitialSection: "mcp"
    property var selectedArtifact: null

    readonly property bool isOpen: panel.activePopover !== "" || panel.slashMenuOpen || panel.fileMenuOpen
    readonly property string effectiveView: {
        if (panel.activePopover !== "") return panel.activePopover;
        if (panel.fileMenuOpen) return "file";
        if (panel.slashMenuOpen) return "slash";
        return "";
    }

    implicitHeight: panel.isOpen ? Math.max(48, Math.round(viewLoader.item ? viewLoader.item.implicitHeight : 0) + 12) : 0
    visible: panel.isOpen
    clip: true

    function focusActiveModal() {
        if (viewLoader.item && typeof viewLoader.item.focusModal === "function") {
            viewLoader.item.focusModal();
        }
    }

    // Flush hairline divider separating drawer from feed above
    Rectangle {
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        height: 1
        color: Theme.surfaceDivider
    }

    Loader {
        id: viewLoader
        anchors.fill: parent
        anchors.topMargin: 6
        anchors.bottomMargin: 6
        anchors.leftMargin: 8
        anchors.rightMargin: 8
        asynchronous: false

        sourceComponent: {
            const v = panel.effectiveView;
            if (v === "slash") return slashComp;
            if (v === "file") return fileComp;
            if (v === "model") return modelComp;
            if (v === "effort") return effortComp;
            if (v === "usage") return usageComp;
            if (v === "project") return projectComp;
            if (v === "resume") return resumeComp;
            if (v === "diff") return diffComp;
            if (v === "rewind") return rewindComp;
            if (v === "admin") return adminComp;
            if (v === "rename" || v === "add_dir" || v === "agents" || v === "artifact" || v === "tasks") return toolsComp;
            return null;
        }

        onLoaded: {
            if (panel.activePopover !== "" && item && typeof item.focusModal === "function") {
                Qt.callLater(() => {
                    if (viewLoader.item && typeof viewLoader.item.focusModal === "function") {
                        viewLoader.item.focusModal();
                    }
                });
            }
        }
    }

    Component {
        id: slashComp
        AgentSlashDrawer {
            controller: panel.controller
            items: panel.slashItems
            selectedIndex: panel.slashSelectedIndex
        }
    }

    Component {
        id: fileComp
        AgentFilePickerDrawer {
            controller: panel.controller
            query: panel.fileQuery
            selectedIndex: panel.fileSelectedIndex
        }
    }

    Component {
        id: modelComp
        AgentModelDrawer {
            controller: panel.controller
        }
    }

    Component {
        id: effortComp
        AgentEffortDrawer {
            controller: panel.controller
        }
    }

    Component {
        id: usageComp
        AgentUsagePanel {
            controller: panel.controller
            session: panel.session
            isSessionLive: panel.isSessionLive
            activeModelLabel: panel.activeModelLabel
        }
    }

    Component {
        id: projectComp
        AgentProjectDrawer {
            controller: panel.controller
        }
    }

    Component {
        id: resumeComp
        AgentResumeDrawer {
            controller: panel.controller
        }
    }

    Component {
        id: diffComp
        AgentDiffDrawer {
            controller: panel.controller
            session: panel.session
        }
    }

    Component {
        id: rewindComp
        AgentRewindDrawer {
            controller: panel.controller
            session: panel.session
            initialTurnIndex: panel.rewindInitialTurnIndex
        }
    }

    Component {
        id: adminComp
        AgentAdminDrawer {
            controller: panel.controller
            initialSection: panel.adminInitialSection
        }
    }

    Component {
        id: toolsComp
        AgentSessionToolsDrawer {
            controller: panel.controller
            mode: panel.activePopover
            session: panel.session
            selectedArtifact: panel.selectedArtifact
        }
    }

    // Helper exposed so AgentsTab can inspect active file picker items cleanly
    function filePickerItems() {
        return (panel.effectiveView === "file" && viewLoader.item) ? AgentService.asList(viewLoader.item.files) : [];
    }
}
