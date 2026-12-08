import AppKit
import WebKit

@MainActor
final class MarkdownCodeCopy: NSObject, WKScriptMessageHandlerWithReply {
    static let world = WKContentWorld.world(name: "PreviewPlusPlus.CodeCopy")
    private let pasteboard: NSPasteboard

    init(pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
    }

    func install(in controller: WKUserContentController) {
        controller.addScriptMessageHandler(self, contentWorld: Self.world, name: "copyCode")
        controller.addUserScript(WKUserScript(
            source: Self.script, injectionTime: .atDocumentEnd,
            forMainFrameOnly: true, in: Self.world
        ))
    }

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) async -> (Any?, String?) {
        guard message.frameInfo.isMainFrame, let code = message.body as? String else {
            return (nil, "Invalid code block.")
        }
        pasteboard.clearContents()
        return (pasteboard.setString(code, forType: .string), nil)
    }

    private static let script = """
    for (const code of document.querySelectorAll('main pre > code')) {
        const pre = code.parentElement;
        const block = document.createElement('div');
        block.className = 'code-block';
        pre.before(block);
        block.append(pre);

        const button = document.createElement('button');
        button.type = 'button';
        button.className = 'copy-code';
        const icon = document.createElement('span');
        icon.className = 'copy-code-icon';
        icon.setAttribute('aria-hidden', 'true');
        const label = document.createElement('span');
        label.className = 'copy-code-label';
        label.setAttribute('aria-live', 'polite');
        const showState = (glyph, text) => {
            icon.textContent = glyph;
            label.textContent = text;
            button.title = text;
        };
        const reset = () => showState('📋', 'Copy code');
        reset();
        button.append(icon, label);
        block.append(button);

        let resetFeedback;
        button.addEventListener('click', async (event) => {
            if (!event.isTrusted) return;
            clearTimeout(resetFeedback);
            try {
                const copied = await window.webkit.messageHandlers.copyCode.postMessage(code.textContent);
                if (copied) showState('✓', 'Code copied');
                else showState('!', 'Copy failed');
            } catch {
                showState('!', 'Copy failed');
            }
            resetFeedback = setTimeout(reset, 1800);
        });
    }
    """
}
