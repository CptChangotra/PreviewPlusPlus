/// Finds text on a page. Copying a link and opening it must count matches the same way, so both use this.
enum EPUBPassageScript {
    static let functions = #"""
    const readPage = () => {
        // A drawing that is a chapter of its own has no body.
        const walker = document.createTreeWalker(document.body ?? document.documentElement, NodeFilter.SHOW_TEXT, {
            acceptNode: node => node.parentElement.closest('script,style,[hidden]') ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT
        });
        let corpus = '';
        const nodes = [];
        while (walker.nextNode()) {
            const node = walker.currentNode;
            nodes.push({ node, start: corpus.length, end: corpus.length + node.length });
            corpus += node.data;
        }
        return { corpus, nodes };
    };
    // Every place the text starts, also inside another match, so that each one has its own number.
    const findText = (corpus, text) => {
        const slash = String.fromCharCode(92);
        const special = '.+*?^$' + '{}' + '()|[]' + slash;
        const literal = text.trim().split(/\s+/).map(part =>
            [...part].map(ch => special.includes(ch) ? slash + ch : ch).join('')
        ).join(slash + 's*');
        const matches = [];
        if (!literal) return matches;
        const pattern = new RegExp(literal, 'gu');
        for (let match; (match = pattern.exec(corpus));) {
            matches.push(match);
            pattern.lastIndex = match.index + (corpus.codePointAt(match.index) > 0xFFFF ? 2 : 1);
        }
        return matches;
    };
    // The first words of a range, and which match of them on the page it starts at.
    const openingWords = (range) => {
        const { corpus, nodes } = readPage();
        let text = '', start = -1, lastBlock = null;
        for (const entry of nodes) {
            if (text.length > 400) break;
            if (!range.intersectsNode(entry.node)) continue;
            const from = entry.node === range.startContainer ? range.startOffset : 0;
            const to = entry.node === range.endContainer ? range.endOffset : entry.node.length;
            const piece = entry.node.data.slice(from, to);
            if (!piece.trim() && start < 0) continue;
            if (start < 0) start = entry.start + from + piece.length - piece.trimStart().length;
            const block = entry.node.parentElement.closest('p,div,li,td,th,dt,dd,h1,h2,h3,h4,h5,h6,blockquote,pre,section,body');
            // Paragraphs can touch in the file, and the words should still read apart in the link.
            text += (lastBlock && block !== lastBlock ? ' ' : '') + piece;
            lastBlock = block;
        }
        const words = text.trim().split(/\s+/).slice(0, 8);
        while (words.length > 1 && words.join(' ').length > 60) words.pop();
        // Some languages have no spaces between words.
        if (words.length === 1) words[0] = [...words[0]].slice(0, 24).join('');
        const opening = words.join(' ');
        const before = findText(corpus, opening).filter(match => match.index <= start).length;
        return { opening, occurrence: Math.max(0, before - 1) };
    };
    """#
}
