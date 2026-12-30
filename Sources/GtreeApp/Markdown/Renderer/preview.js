'use strict';

// Markdown from repositories is untrusted. Raw HTML stays escaped (comments
// are hidden), network access is disabled by the CSP, and Mermaid is strict.
const markdown = window.markdownit({ html: true, linkify: true, typographer: false });
const documentRoot = document.getElementById('document');
const escapedHTML = (tokens, index) => markdown.utils.escapeHtml(tokens[index].content.replace(/<!--[\s\S]*?-->/g, ''));
markdown.renderer.rules.html_inline = escapedHTML;
markdown.renderer.rules.html_block = escapedHTML;

markdown.core.ruler.after('inline', 'gtree-task-lists', (state) => {
    for (let index = 2; index < state.tokens.length; index++) {
        const token = state.tokens[index];
        if (token.type !== 'inline' || state.tokens[index - 1].type !== 'paragraph_open' ||
            state.tokens[index - 2].type !== 'list_item_open' || token.children?.[0]?.type !== 'text') continue;
        const first = token.children[0];
        const task = first.content.match(/^\[([ xX])\][ \t]+/);
        if (!task) continue;
        first.content = first.content.slice(task[0].length);
        const checkbox = new state.Token('gtree_checkbox', 'input', 0);
        checkbox.meta = { checked: task[1].toLowerCase() === 'x' };
        token.children.unshift(checkbox);
        state.tokens[index - 2].attrJoin('class', 'task-item');
    }
});
markdown.renderer.rules.gtree_checkbox = (tokens, index) =>
    `<input type="checkbox" disabled${tokens[index].meta.checked ? ' checked' : ''}>`;
markdown.renderer.rules.table_open = (tokens, index, options, env, self) =>
    `<div class="table-scroll">${self.renderToken(tokens, index, options)}`;
markdown.renderer.rules.table_close = (tokens, index, options, env, self) =>
    `${self.renderToken(tokens, index, options)}</div>`;
const originalFence = markdown.renderer.rules.fence;
markdown.renderer.rules.fence = (tokens, index, options, env, self) => {
    const token = tokens[index];
    if (token.info.trim().split(/\s+/)[0].toLowerCase() !== 'mermaid') {
        return originalFence(tokens, index, options, env, self);
    }
    return `<figure class="diagram"><pre><code class="mermaid-source">${markdown.utils.escapeHtml(token.content)}</code></pre></figure>`;
};

const originalImage = markdown.renderer.rules.image;
markdown.renderer.rules.image = (tokens, index, options, env, self) => {
    const token = tokens[index];
    token.attrSet('data-gtree-source', token.attrGet('src'));
    token.attrs = token.attrs.filter(([name]) => name !== 'src');
    return originalImage(tokens, index, options, env, self);
};

window.mermaid.initialize({
    startOnLoad: false,
    securityLevel: 'strict',
    theme: 'base',
    fontFamily: '-apple-system, BlinkMacSystemFont, sans-serif',
    htmlLabels: false,
    themeVariables: {
        darkMode: true,
        background: '#17191e',
        primaryColor: '#183b30',
        primaryTextColor: '#edf5f0',
        primaryBorderColor: '#39bc91',
        secondaryColor: '#29283b',
        tertiaryColor: '#24282f',
        lineColor: '#9da9af',
        textColor: '#e5e7ed',
        mainBkg: '#20292a',
        nodeBorder: '#39bc91',
        clusterBkg: '#20242b',
        clusterBorder: '#505862',
    },
});

function assignHeadingAnchors() {
    const slugs = new Map();
    for (const heading of documentRoot.querySelectorAll('h1,h2,h3,h4,h5,h6')) {
        const base = heading.textContent.trim().toLowerCase().replace(/[^\p{L}\p{N}\s_-]/gu, '').replace(/\s+/g, '-');
        const count = slugs.get(base) || 0;
        heading.id = count === 0 ? base : `${base}-${count}`;
        slugs.set(base, count + 1);
    }
}

function renderFrontMatter(source) {
    const match = source.match(/^\uFEFF?---[ \t]*\r?\n([\s\S]*?)\r?\n(?:---|\.\.\.)[ \t]*(?:\r?\n|$)/);
    if (!match || !/^[\w-]+\s*:/m.test(match[1])) {
        documentRoot.innerHTML = markdown.render(source);
        return;
    }
    documentRoot.innerHTML = markdown.render(source.slice(match[0].length));
    const details = document.createElement('details');
    details.className = 'metadata';
    const summary = document.createElement('summary');
    summary.textContent = 'Document metadata';
    const content = document.createElement('pre');
    content.textContent = match[1];
    details.append(summary, content);
    documentRoot.prepend(details);
}

function addDiagramControls(figure, svg) {
    const width = svg.viewBox.baseVal.width || svg.getBoundingClientRect().width;
    if (!width) return;
    const viewport = document.createElement('div');
    viewport.className = 'diagram-viewport';
    const controls = document.createElement('div');
    controls.className = 'diagram-controls';
    const button = (label, text, action) => {
        const element = document.createElement('button');
        element.type = 'button';
        element.title = label;
        element.setAttribute('aria-label', label);
        element.textContent = text;
        element.addEventListener('click', action);
        return element;
    };
    const fit = () => {
        svg.style.width = `${width}px`;
        svg.style.maxWidth = '100%';
        viewport.scrollLeft = 0;
    };
    const zoom = (factor) => {
        const previousWidth = svg.getBoundingClientRect().width;
        const nextWidth = Math.min(width * 4, Math.max(Math.min(width, 160), previousWidth * factor));
        const center = (viewport.scrollLeft + viewport.clientWidth / 2) / Math.max(previousWidth, 1);
        svg.style.maxWidth = 'none';
        svg.style.width = `${nextWidth}px`;
        viewport.scrollLeft = Math.max(0, center * nextWidth - viewport.clientWidth / 2);
    };
    controls.append(button('Zoom diagram out', '−', () => zoom(0.8)),
        button('Fit diagram to width', 'Fit', fit), button('Zoom diagram in', '+', () => zoom(1.25)));
    viewport.append(svg);
    figure.append(controls, viewport);
    fit();
}

async function renderDiagrams() {
    const diagrams = [...documentRoot.querySelectorAll('figure.diagram')];
    for (const [index, figure] of diagrams.entries()) {
        const original = figure.firstElementChild;
        const source = original.textContent;
        const id = `gtree-diagram-${index}`;
        try {
            const { svg } = await window.mermaid.render(id, source);
            figure.innerHTML = svg;
            const element = figure.querySelector('svg');
            if (element) addDiagramControls(figure, element);
        } catch (error) {
            const message = document.createElement('div');
            message.className = 'diagram-error';
            message.textContent = `Unable to render diagram: ${error.shortMessage || error.message || error}`;
            figure.insertBefore(message, original);
            document.getElementById(id)?.remove();
            document.getElementById(`d${id}`)?.remove();
        }
    }
}

async function renderImages() {
    const decoding = [];
    for (const image of documentRoot.querySelectorAll('img[data-gtree-source]')) {
        const source = image.dataset.gtreeSource;
        let data = null;
        if (/^data:image\/(?:png|jpeg|gif|webp|svg\+xml);/i.test(source)) data = source;
        else {
            try { data = await window.webkit.messageHandlers.documentImage.postMessage(source); }
            catch { /* The image is unavailable in this preview. */ }
        }
        if (typeof data === 'string' && data.startsWith('data:image/')) {
            image.src = data;
            decoding.push(image.decode().catch(() => {}));
        } else {
            const fallback = document.createElement('span');
            fallback.className = 'image-unavailable';
            fallback.textContent = image.alt || 'Image unavailable';
            fallback.title = 'Image unavailable in this document preview';
            image.replaceWith(fallback);
        }
    }
    await Promise.all(decoding);
}

let rendering = false;

function reportReadingPosition() {
    if (!rendering) window.webkit.messageHandlers.documentScroll?.postMessage(window.scrollY);
}

window.addEventListener('scroll', reportReadingPosition, { passive: true });

window.renderMarkdown = async (source, anchor, offset) => {
    rendering = true;
    try {
        renderFrontMatter(source);
        assignHeadingAnchors();
        window.scrollTo(0, 0);
        await renderDiagrams();
        await renderImages();
        if (offset !== null) window.scrollTo(0, offset);
        else if (anchor) window.scrollToHeading(anchor);
    } finally {
        rendering = false;
    }
};

window.scrollToHeading = (id) => {
    const heading = document.getElementById(id);
    if (heading) heading.scrollIntoView({ block: 'start' });
};

documentRoot.addEventListener('click', (event) => {
    const anchor = event.target.closest('a');
    if (!anchor) return;
    event.preventDefault();
    if (!event.isTrusted) return;
    const href = anchor.getAttribute('href') || anchor.getAttribute('xlink:href');
    if (!href) return;
    if (href.startsWith('#')) {
        try { window.scrollToHeading(decodeURIComponent(href.slice(1))); } catch { /* Invalid fragment. */ }
    } else {
        reportReadingPosition();
        window.webkit.messageHandlers.documentLink.postMessage(href);
    }
});
