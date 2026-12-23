let view
globalThis.openBook = async cfi => {
    let stage = 'Loading foliate-js'
    try {
        await import('./foliate-js/view.js')
        view = document.createElement('foliate-view')
        document.body.append(view)
        listen(view)

        stage = 'Reading the EPUB file'
        const response = await fetch('reader://app/book')
        if (!response.ok) throw new Error('Reader returned ' + response.status)
        const file = new File([await response.blob()], 'book.epub', { type: 'application/epub+zip' })
        stage = 'Opening the EPUB archive'
        await view.open(file)
        const chapters = []
        function collect(items, depth = 0) {
            for (const item of items ?? []) {
                if (item.href) chapters.push({ title: item.label?.trim() || item.href, depth, href: item.href })
                collect(item.subitems, depth + 1)
            }
        }
        collect(view.book.toc)
        globalThis.goToChapter = index => view.goTo(chapters[index].href)
        webkit.messageHandlers.contents.postMessage(chapters.map(({ title, depth }) => ({ title, depth })))
        view.renderer.removeAttribute('animated')
        view.renderer.setAttribute('max-column-count', '1')
        stage = 'Displaying the page'
        await view.init({ lastLocation: cfi || undefined, showTextStart: false })
        return null
    } catch (error) {
        const location = error?.sourceURL ? ' (' + error.sourceURL.split('/').pop() + ':' + error.line + ')' : ''
        return stage + ' — ' + String(error) + location
    }
}

function scrollPage(renderer, down, edge = false) {
    for (const { doc } of renderer.getContents()) {
        const page = doc?.scrollingElement
        if (!page || page.clientHeight <= 0) continue
        const before = page.scrollTop
        const end = Math.max(0, page.scrollHeight - page.clientHeight)
        const top = edge ? (down ? end : 0) : before + (down ? 80 : -80)
        page.scrollTo({ top: Math.max(0, Math.min(end, top)), behavior: 'instant' })
        if (page.scrollTop !== before) return true
    }
    return false
}

globalThis.navigateBook = async key => {
    const renderer = view?.renderer
    if (!renderer) return
    if (key === 'g' || key === 'G') return scrollPage(renderer, key === 'G', true)
    if (key === '}') return renderer.nextSection?.()
    if (key === '{') {
        const index = renderer.getContents()[0]?.index
        if (index == null) return
        const moved = scrollPage(renderer, false, true)
        if (renderer.page > 1) return view.goTo(index)
        if (moved) return
        return renderer.prevSection?.()
    }
    if (key === 'l') return view.next()
    const down = key !== 'k'
    if (renderer.scrolled) return down ? view.next(80) : view.prev(80)
    if (scrollPage(renderer, down)) return
    if (down) return view.next()
    if (renderer.atStart) return
    await view.prev()
    scrollPage(renderer, true, true)
}

function listen(view) {
    view.addEventListener('relocate', ({ detail }) => {
        if (detail.cfi) webkit.messageHandlers.position.postMessage(detail.cfi)
    })

    view.addEventListener('load', ({ detail: { doc } }) => {
        let timer
        doc.addEventListener('selectionchange', () => {
            clearTimeout(timer)
            timer = setTimeout(() => {
                const text = doc.getSelection()?.toString()
                if (text?.trim()) webkit.messageHandlers.selection.postMessage(text)
            }, 150)
        })
    })
}

async function searchSection(index, query) {
    const sections = view.book.sections
    if (index >= sections.length) return null
    const section = sections[index]
    if (!section.createDocument) return []
    const { searchMatcher } = await import('./foliate-js/search.js')
    const { textWalker } = await import('./foliate-js/text-walker.js')
    const matcher = searchMatcher(textWalker, { defaultLocale: view.language })
    const doc = await section.createDocument()
    return Array.from(matcher(doc, query), ({ range, excerpt }) => ({
        text: excerpt.pre + range.toString() + excerpt.post,
        cfi: view.getCFI(index, range),
    }))
}

let lastMatch
async function showMatch(cfi) {
    const { Overlayer } = await import('./foliate-js/overlayer.js')
    if (lastMatch) await view.deleteAnnotation(lastMatch)
    await view.goTo(cfi)
    lastMatch = { value: cfi }
    view.addEventListener('draw-annotation', ({ detail }) =>
        detail.draw(Overlayer.highlight, { color: 'gold' }), { once: true })
    await view.addAnnotation(lastMatch)
}
