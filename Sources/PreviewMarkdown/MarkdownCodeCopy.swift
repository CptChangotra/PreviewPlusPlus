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
    // WebKit can't display an NSImage directly. Match the macOS doc.on.doc outline.
    const copyPath = [
        'M5.1 4.7V3Q5.1 1.55 6.55 1.55H9Q9.85 1.55 10.4 2.1L13.4 5.1Q14 5.7 14 6.55V11.9Q14 13.35 12.55 13.35H10.9',
        'M9.85 1.8V5.25Q9.85 5.95 10.55 5.95H13.9',
        'M3.45 4.7H5.9Q6.75 4.7 7.3 5.25L10.3 8.25Q10.9 8.85 10.9 9.7V15.05Q10.9 16.5 9.45 16.5H3.45Q2 16.5 2 15.05V6.15Q2 4.7 3.45 4.7Z',
        'M6.1 4.75V8.9Q6.1 9.6 6.8 9.6H10.85'
    ].join(' ');
    const checkPath = 'M2.5 9.5L6.5 13.5L14 4.5';
    const errorPath = 'M8 5.5V10M8 12.5V12.6M15 9A7 7 0 1 1 1 9A7 7 0 1 1 15 9Z';
    const svgNS = 'http://www.w3.org/2000/svg';
    globalThis.__pppEnhanceCodeBlocks = () => {
        for (const code of document.querySelectorAll('main pre > code')) {
            const pre = code.parentElement;
            if (!pre || pre.parentElement?.classList.contains('code-block')) continue;
            const block = document.createElement('div');
            block.className = 'code-block';
            pre.before(block);
            block.append(pre);

            const langClass = [...code.classList].find(c => c.startsWith('language-'));
            const lang = langClass ? langClass.slice('language-'.length) : '';
            if (lang) {
                const langLabel = document.createElement('span');
                langLabel.className = 'code-language';
                langLabel.textContent = lang;
                block.append(langLabel);
            }

            const button = document.createElement('button');
            button.type = 'button';
            button.className = 'copy-code';
            const icon = document.createElementNS(svgNS, 'svg');
            icon.setAttribute('class', 'copy-code-icon');
            icon.setAttribute('viewBox', '0 0 16 18');
            icon.setAttribute('aria-hidden', 'true');
            const path = document.createElementNS(svgNS, 'path');
            icon.append(path);
            const label = document.createElement('span');
            label.className = 'copy-code-label';
            label.setAttribute('aria-live', 'polite');
            const showState = (outline, text) => {
                path.setAttribute('d', outline);
                label.textContent = text;
                button.title = text;
            };
            const reset = () => showState(copyPath, 'Copy code');
            reset();
            button.append(icon, label);
            block.append(button);

            let resetFeedback;
            button.addEventListener('click', async (event) => {
                if (!event.isTrusted) return;
                clearTimeout(resetFeedback);
                try {
                    const copied = await window.webkit.messageHandlers.copyCode.postMessage(code.textContent);
                    if (copied) showState(checkPath, 'Copied to clipboard!');
                    else showState(errorPath, 'Copy failed');
                } catch {
                    showState(errorPath, 'Copy failed');
                }
                resetFeedback = setTimeout(reset, 1800);
            });
        }
    };
    globalThis.__pppEnhanceCodeBlocks();
    """
}
