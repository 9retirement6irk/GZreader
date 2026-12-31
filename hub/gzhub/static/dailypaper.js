/* Daily paper settings. The server-rendered form owns the draft, including fields on inactive tabs. */
(() => {
'use strict';
const shapes={
 devices:'M11 17H4q-2 0-2-2V6q0-2 2-2h14q2 0 2 2v1M6 21h5m-2 0v-4M15 10h6q1 0 1 1v9q0 1-1 1h-6q-1 0-1-1v-9q0-1 1-1M18 18h.1',
 ai:'M10 4q1 8 8 9-7 1-8 9-1-8-8-9 7-1 8-9ZM19 2v6m-3-3h6m-3 12v4m-2-2h4',
 custom:'M3 6h4m4 0h10M3 12h11m4 0h3M3 18h4m4 0h10M9 4a2 2 0 1 1 0 4 2 2 0 1 1 0-4M16 10a2 2 0 1 1 0 4 2 2 0 1 1 0-4M9 16a2 2 0 1 1 0 4 2 2 0 1 1 0-4',
 page:'M13 2H6Q4 2 4 4v16q0 2 2 2h12q2 0 2-2V9l-7-7v6q0 1 1 1h6M8 13h8m-8 4h8',
 news:'M6 4h15v14q0 2-2 2H4q-2 0-2-2V8h4m0-4v14q0 2-2 2M10 8h4v4h-4zM17 8h1m-1 4h1m-8 4h8',
 eye:'M2 12Q12-4 22 12 12 28 2 12ZM15.2 12a3.2 3.2 0 1 0-6.4 0 3.2 3.2 0 1 0 6.4 0',
 check:'M4 12l5 5L20 6', ok:'M21 12a9 9 0 1 1-18 0 9 9 0 1 1 18 0M8 12l3 3 5-6',
 sun:'M2 21h20M2 17h20M6.5 17a5.5 5.5 0 0 1 11 0M12 8V2m-3 3 3-3 3 3M3 9l2 2m14 0 2-2',
 clock:'M21 12a9 9 0 1 1-18 0 9 9 0 1 1 18 0M12 6v6l4 2',
 plus:'M5 12h14M12 5v14',minus:'M5 12h14',down:'M6 9l6 6 6-6',back:'M15 6l-6 6 6 6',next:'M9 6l6 6-6 6',close:'M6 6l12 12M18 6 6 18',
 expand:'M9 4H4v5m11-5h5v5M4 15v5h5m11-5v5h-5',
 edit:'M14 6l4 4M4 16 17 3q1-1 2 0l2 2q1 1 0 2L8 20l-5 1Z',
 trash:'M3 6h18M9 6V3h6v3M5 6l1 15h12l1-15M10 10v7m4-7v7',
 feed:'M4 5q15 0 15 15M4 11q9 0 9 9M6 19a1 1 0 1 0-2 0 1 1 0 0 0 2 0',
 list:'M9 6h12M9 12h12M9 18h12M3 6h1M3 12h1M3 18h1',
 pen:'M3 21l5-13 9-3 2 2-3 9-13 5ZM3 21l8-8M15 4l5 5M12 10a1.5 1.5 0 1 0 0 3 1.5 1.5 0 1 0 0-3'
}
const $=s=>document.querySelector(s)
const all=s=>[...document.querySelectorAll(s)]
const esc=s=>String(s??'').replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;').replaceAll('"','&quot;')
const icon=(name,cls='')=>`<svg class="i ${cls}" viewBox="0 0 24 24" aria-hidden="true"><path d="${shapes[name]}"/></svg>`
const named=(n,word)=>n+' '+word+(n===1?'':'s')
const toast=t=>{clearTimeout(delay);$('#toast').textContent=t;delay=setTimeout(()=>$('#toast').textContent='',3200)}
const btn=(action,label,img='',cls='btn',id='')=>`<button type="button" data-action="${action}" data-id="${esc(id)}" class="${cls}" aria-label="${esc(label)}" title="${esc(label)}">${img?icon(img):''}${cls.includes('square')?'':esc(label)}</button>`
const dialog=$('dialog')
const modalButtons=label=>`<div class="actions">${btn('close','Cancel')}<button type="submit" class="btn primary">${label}</button></div>`
function openDialog(title,content,preview=false){
 dialog.className=preview?'preview':''
 dialog.innerHTML=`<div class="topline"><h2 id="modalTitle">${esc(title)}</h2>${btn('close','Close','close','square flat')}</div>${content}`
 if(!dialog.open)dialog.showModal()
}

const prefix = $('.layout').dataset.prefix
const base = prefix + '/dailypaper'
const form = $('#settings'), fields = form.elements
const payload = () => new URLSearchParams(new FormData(form))
const tabs = all('#tabs button')
let delay, changed = false, saving = false, paper = null, activeTab = ''
for (const el of all('[data-icon]')) el.outerHTML = icon(el.dataset.icon, el.dataset.icon === 'clock' ? 'clock' : '')
document.addEventListener('error', e => {
    if (e.target.matches?.('.river')) e.target.hidden = true
}, true)
const mobile = document.createElement('nav')
mobile.className = 'mobile-links'
for (const link of all('.top .tab')) mobile.append(link.cloneNode(true))
$('.rail').prepend(mobile)
$('.crumb').onclick = () => {
    const open = $('aside').classList.toggle('open')
    $('.crumb').setAttribute('aria-expanded', open)
    if (open) {
        $('aside').scrollIntoView({block:'nearest'})
        $('aside a.subtab.on').focus({preventScroll:true})
    }
}

function showTab(key, focus = false) {
    if (!fields.on.checked || !tabs.some(t => t.id === 'tab-' + key)) key = 'setup'
    activeTab = key
    for (const tab of tabs) {
        const current = tab.id === 'tab-' + key
        tab.tabIndex = current ? 0 : -1
        tab.setAttribute('aria-selected', current)
        tab.disabled = !fields.on.checked && !current
        const panel = document.getElementById(tab.getAttribute('aria-controls'))
        panel.hidden = !current
        panel.setAttribute('role', 'tabpanel')
        if (focus && current) tab.focus({preventScroll:true})
    }
    $('#written').hidden = key !== 'sections' || changed
    form.action = base + '/settings#' + key
    history.replaceState(null, '', base + (key === 'setup' ? '' : '#' + key))
    if (focus && $('#tabs').getBoundingClientRect().top < 1) $('#tabs').scrollIntoView()
}
for (const tab of tabs) tab.onclick = () => showTab(tab.id.slice(4), true)
$('#tabs').onkeydown = e => {
    if (!fields.on.checked) return
    const i = tabs.indexOf(e.target)
    const index = {ArrowLeft:(i+tabs.length-1)%tabs.length, ArrowRight:(i+1)%tabs.length, Home:0, End:tabs.length-1}[e.key]
    if (index != null) {
        e.preventDefault()
        showTab(tabs[index].id.slice(4), true)
    }
}
function fromHash() {
    showTab(location.hash === '#dp-order' ? 'stories' : location.hash.slice(1))
}
window.addEventListener('hashchange', fromHash)

// The saved form still contains inactive values, such as the hour when preparation is off.
function availability() {
    const on = fields.on.checked, ahead = fields.ahead.checked, ai = fields.order.value === 'ai'
    $('#row-ahead').hidden = $('#panel-setup .card:last-child').hidden = !on
    $('#local').hidden = on
    $('#preview').setAttribute('aria-disabled', !on)
    $('#readers').hidden = !ahead
    $('#on-demand').hidden = ahead
    for (const [el, enabled] of [[$('.time'), ahead], [$('#row-ai_good'), ai]]) {
        el.inert = !enabled
        el.classList.toggle('dim', !enabled)
    }
    $('#row-ai_good .small').textContent = ai ? 'Give hopeful stories priority when AI orders the paper.' :
        'Choose AI editor under Stories → Story order to use this.'
    $('#order-help').textContent = ai ? 'Applies to everyone. If AI is unavailable, sections are mixed.' :
        fields.order.value === 'kindle' ? 'Each reader keeps their own story order.' : 'Replaces each Kindle’s story order.'
    if (fields.paper_model) {
        const other = fields.paper_model.value === '*'
        fields.paper_model_other.hidden = !other
        fields.paper_model_other.required = other && on
        fields.paper_model_other.setCustomValidity(other && on && !fields.paper_model_other.value.trim() ? 'Enter a model name.' : '')
    }
    for (const el of all('.number input')) {
        el.previousElementSibling.disabled = +el.value <= +el.min
        el.nextElementSibling.disabled = +el.value >= +el.max
    }
}
for (const b of all('[data-step]')) b.onclick = () => {
    b.parentNode.querySelector('input').stepUp(+b.dataset.step)
    change()
}
for (const group of all('.group')) group.onclick = () => {
    const inputs = [...group.closest('.topic').querySelectorAll('input')]
    const checked = !inputs.every(el => el.checked)
    for (const input of inputs) input.checked = checked
    change()
}

// Chips enhance the comma-separated fields. Preserve pending text when another control changes.
const phrases = all('.phrases')
function chips(input) {
    const label = input.parentNode
    const title = label.firstElementChild.textContent
    const holder = document.createElement('div')
    holder.className = 'field'
    holder.innerHTML = '<span>' + esc(title) + '</span><div class="keywords"><input type="text" aria-label="' + esc(title) + '"></div>'
    label.hidden = true
    label.after(holder)
    const box = holder.lastElementChild, entry = box.lastElementChild
    function draw() {
        const words = input.value.split(',').map(w => w.trim()).filter(Boolean)
        entry.placeholder = words.length ? 'Add another…' : input.placeholder
        box.querySelectorAll('button').forEach(b => b.remove())
        words.forEach((word, index) => {
            const pill = document.createElement('button')
            pill.type = 'button'
            pill.className = 'pill'
            pill.setAttribute('aria-label', 'Remove ' + word)
            pill.innerHTML = esc(word) + icon('close')
            pill.onclick = () => {
                input.value = words.filter((_, i) => i !== index).join(', ')
                draw()
                change()
                entry.focus()
            }
            box.insertBefore(pill, entry)
        })
    }
    function commit() {
        const words = input.value.split(',').map(w => w.trim()).filter(Boolean)
        for (const raw of entry.value.split(',')) {
            const word = raw.trim().replace(/\s+/g, ' ')
            if (!word || words.some(w => w.toLowerCase() === word.toLowerCase())) continue
            if (words.length === 20 || word.length > 40) {
                entry.setCustomValidity('Use up to 20 phrases of 40 characters each.')
                toast(entry.validationMessage)
                return
            }
            words.push(word)
        }
        entry.setCustomValidity('')
        input.value = words.join(', ')
        entry.value = ''
        draw()
        change()
    }
    input.redraw = () => { entry.setCustomValidity(''); draw() }
    entry.oninput = () => entry.setCustomValidity('')
    entry.onblur = () => { if (entry.value) commit() }
    entry.onkeydown = e => {
        if (!e.isComposing && ['Enter', ','].includes(e.key)) { e.preventDefault(); commit() }
    }
    draw()
}
phrases.forEach(chips)

// Household feeds and AI sections. No URLs in the overview or in status messages.
const records = key => all('#records-' + key + ' .record')
const inputs = el => [...el.querySelectorAll('input[type=text],textarea')]
const toggle = el => el.querySelector('input[type=checkbox]')
const occupied = el => !!inputs(el).at(-1).value
const entryTitle = row => {
    const [name,,url] = inputs(row)
    if (name.value || !url) return name.value
    try { return new URL(url.value).hostname } catch { return 'Household feed' }
}
function list(key) {
    const rows = records(key), feeds = key === 'f'
    const used = rows.filter(occupied)
    const add = $('[data-add=' + key + ']')
    add.disabled = used.length >= rows.length
    add.onclick = () => edit(key, rows.find(r => !occupied(r)))
    if (!feeds) {
        $('#section-count').textContent = used.length + ' of ' + rows.length + ' sections'
        $('#records-a .zero')?.remove()
        if (!used.length) $('#records-a').insertAdjacentHTML('afterbegin', '<div class="zero">' + icon('news') +
            '<h3>No AI sections yet</h3><p class="small">Start with a suggestion below or write your own.</p></div>')
        for (const idea of all('#ideas .entry')) {
            const title = idea.querySelector('h3').textContent
            idea.hidden = used.some(r => entryTitle(r).toLowerCase() === title.toLowerCase())
            idea.querySelector('button').onclick = () => edit(key, rows.find(r => !occupied(r)), [title, idea.querySelector('p').textContent])
        }
        $('#ideas').closest('.card').hidden = add.disabled || !$('#ideas .entry:not([hidden])')
    }
    for (const row of rows) {
        row.hidden = !occupied(row)
        if (row.hidden) continue
        row.classList.add('entry')
        row.querySelector('.stack').hidden = true
        const title = entryTitle(row)
        const [, desc] = inputs(row)
        row.querySelector('.description')?.remove()
        row.insertAdjacentHTML('afterbegin', '<div class="description"><h3>' + esc(title) + '</h3><p>' +
            esc(desc.value || 'Around here') + '</p></div>')
        toggle(row).setAttribute('aria-label', 'Include ' + title)
        const tools = row.querySelector('.tools')
        tools.querySelectorAll('button').forEach(b => b.remove())
        tools.insertAdjacentHTML('beforeend', btn('edit','Edit '+title,'edit','square flat') +
            btn('delete','Remove '+title,'trash','square flat danger'))
        tools.querySelector('[data-action=edit]').onclick = () => edit(key, row)
        tools.querySelector('[data-action=delete]').onclick = () => {
            openDialog('Remove ' + title + '?', '<form class="stack"><p>Save changes to remove it from the household’s paper.</p>' + modalButtons('Remove') + '</form>')
            $('dialog form').onsubmit = e => {
                e.preventDefault()
                dialog.close()
                inputs(row).forEach(el => el.value = '')
                toggle(row).checked = true
                list(key)
                change()
                add.focus()
            }
        }
    }
}

function edit(key, row, preset) {
    const feed = key === 'f', fresh = !occupied(row), kind = feed ? 'feed' : 'section'
    openDialog((fresh ? 'Add ' : 'Edit ') + (feed ? 'household feed' : 'AI section'),
        '<form class="stack">' + (feed ? '<p class="notice">This feed will be shared with all readers.</p>' : '') +
        modalButtons((fresh ? 'Add ' : 'Update ') + kind) + '</form>')
    const editor = $('dialog form'), copy = row.querySelector('.stack').cloneNode(true)
    copy.hidden = false
    editor.prepend(copy)
    const boxes = inputs(copy)
    boxes.forEach((el, i) => {
        el.value = preset ? preset[i] : inputs(row)[i].value
        el.required = !feed || i === 2
        el.removeAttribute('name')
    })
    boxes[0].focus()
    editor.oninput = () => boxes.forEach(el => el.setCustomValidity(''))
    editor.onsubmit = e => {
        e.preventDefault()
        const values = boxes.map(el => el.value.trim())
        const match = feed ? 2 : 0
        if (feed) {
            let url = values[2]
            if (!url.includes('://')) url = 'https://' + url
            try {
                if (!/^https?:\/\/[^\s]{3,2000}$/i.test(url) || !new URL(url).hostname) throw Error()
                values[2] = url.replace(/^https?:/i, s => s.toLowerCase())
            } catch { boxes[2].setCustomValidity('Enter an HTTP or HTTPS feed address.') }
        } else {
            values[0] = values[0].replace(/\s+/g, ' ')
            boxes.forEach((el, i) => { if (!values[i]) el.setCustomValidity('Enter a value.') })
        }
        const norm = v => feed ? v : v.toLowerCase()
        if (records(key).some(r => r !== row && norm(inputs(r)[match].value) === norm(values[match]))) {
            boxes[match].setCustomValidity('This ' + kind + ' already exists.')
        }
        if (!editor.reportValidity()) return
        inputs(row).forEach((el, i) => el.value = values[i])
        if (fresh) toggle(row).checked = true
        dialog.close()
        list(key)
        change()
        row.querySelector('[data-action=edit]').focus()
    }
}

// No fetch until the manager asks. The small front page starts as an outline of this household's choices.
function masthead(day) {
    return '<span class="masthead">The Daily Paper</span><span class="dateline"><span>' +
        esc(day) + '</span><span>Household edition</span></span>'
}
function art(id) {
    return '<img class="river" alt="" src="' + esc(id ? prefix + '/paper/pictures/' + encodeURIComponent(id) : base + '/river.png') + '">'
}
function cover(feeds, groups, time) {
    const stories = paper?.stories || []
    const first = stories[0]
    const day = paper?.day || new Date().toLocaleDateString('en-US', {weekday:'short',month:'short',day:'numeric',year:'numeric'})
    const headline = first?.title || (feeds.length ? 'Your household’s daily edition' : 'Choose your first source')
    const intro = first ? first.text : (feeds.length ? 'Preview today’s stories from ' + feeds.slice(0,3).join(', ') +
        (feeds.length > 3 ? ' and more.' : '.') : 'Add a feed or choose the sources you want to read together.')
    const below = first ? stories.slice(1,3).map(s => [s.section,s.title]) :
        [['Sections', groups.slice(0,3).join(' · ') || 'None selected'], ['Delivery',time]]
    return '<span class="news">' + masthead(day) + art(first?.picture) +
        '<span class="kicker">' + esc(first ? first.section + ' · ' + first.feed : 'Edition overview') +
        '</span><span class="headline">' + esc(headline) + '</span><span class="lede">' + esc(intro.slice(0,170)) + '</span>' +
        (below.length ? '<span class="below">' + below.map(([name,title]) => '<span><span class="kicker">' + esc(name) +
        '</span><b>' + esc(title) + '</b></span>').join('') + '</span>' : '') +
        '<span class="rule"><span>' + (first ? 'Front page' : 'Preview paper') + '</span><span>' +
        (first ? stories.length + (stories.length === 1 ? ' story' : ' stories') : 'GZreader') + '</span></span></span>'
}
function overview() {
    const feeds = [], groups = new Set()
    for (const topic of all('.topic')) {
        const selected = topic.querySelectorAll('input:checked')
        if (selected.length) groups.add(topic.querySelector('h3').textContent)
        for (const input of selected) feeds.push(input.parentNode.textContent.trim())
        topic.querySelector('button').textContent = selected.length === topic.querySelectorAll('input').length ? 'Clear' : 'Select all'
    }
    $('#included').textContent = feeds.length + ' of ' + all('.choice').length
    for (const row of records('f')) {
        if (!occupied(row) || !toggle(row).checked) continue
        feeds.push(entryTitle(row))
        groups.add(inputs(row)[1].value || 'Around here')
    }
    for (const row of records('a')) if (occupied(row) && toggle(row).checked) groups.add(entryTitle(row))
    const time = fields.ahead.checked ? fields.hour.selectedOptions[0].textContent + ' local' : 'On demand'
    $('#source-count').textContent = feeds.length
    $('#edition').innerHTML = fields.on.checked ?
        '<section class="edition"><div class="topline"><h2>Paper preview</h2>' + btn('preview','Expand preview','expand','square') +
        '</div><div class="desk"><button type="button" class="proof" data-action="preview" aria-label="Read household edition">' +
        cover(feeds,[...groups],time) + '</button></div><div class="boardfoot"><span>' + named(feeds.length,'feed') +
        '</span><i></i><span>' + named(groups.size,'section') + '</span><i></i><span>' + time + '</span></div></section>' :
        '<div class="card zero">' + icon('devices') + '<h2>Made on each Kindle</h2><p class="small">Turn on hub delivery to customize and preview a household edition.</p></div>'
}

async function request(name, body, signal) {
    const response = await fetch(base + '/' + name, {method:'POST', body, signal})
    if (!response.headers.get('Content-Type')?.includes('application/json')) throw Error('Reload the page and sign in again.')
    const data = await response.json()
    if (data.error) throw Error(data.error)
    if (!response.ok) throw Error('Please try again.')
    return data
}
let promptsTimer, promptsRequest
function updatePrompts() {
    clearTimeout(promptsTimer)
    promptsRequest?.abort()
    if (!$('#prompts').open) return
    const target = $('#prompts div')
    target.hidden = true
    promptsTimer = setTimeout(async () => {
        promptsRequest = new AbortController()
        try {
            const texts = await request('prompts', payload(), promptsRequest.signal)
            all('#prompts .prompt').forEach((p,i) => p.textContent = texts[i])
            target.hidden = false
        } catch (err) {
            if (err.name !== 'AbortError') toast('Couldn’t load prompts. ' + err.message)
        }
    }, 250)
}
$('#prompts').ontoggle = updatePrompts

let previewRequest, pageIndex = 0
function read(page) {
    const stories = paper.stories
    const total = Math.ceil(stories.length / 3)
    pageIndex = Math.max(0, Math.min(total - 1, page))
    const articles = stories.slice(3*pageIndex, 3*pageIndex+3).map(s =>
        '<span class="deep"><span class="kicker">' + esc([s.section, s.feed, s.summary ? 'AI summary' : ''].filter(Boolean).join(' · ')) +
        '</span><span class="headline">' + esc(s.title) + '</span>' + (s.picture ? art(s.picture) : '') + esc(s.text) +
        (s.also.length ? '<br>Also reported by ' + esc(s.also.join(', ')) : '') +
        (s.link ? '<a href="' + esc(s.link) + '" target="_blank" rel="noopener noreferrer">Read at ' + esc(s.feed || 'source') + ' ↗</a>' : '') +
        '</span>').join('')
    const note = 'Household feeds only. Preview uses cached AI writing and skips new AI requests.' +
        (paper.failed ? ' Couldn’t reach ' + named(paper.failed, 'feed') + '.' : '') +
        (paper.excluded ? ' Filtered out ' + paper.excluded + '.' : '')
    openDialog('Household edition', '<div class="reader" tabindex="0"><article class="proof"><div class="news">' +
        masthead(paper.day) + articles + '</div></article><p class="explain">' + esc(note) + '</p></div>' +
        '<div class="readerFoot">' + btn('prev','Back','back') + '<span>Page ' + (pageIndex+1) + ' of ' + total + '</span>' +
        btn('next','Next','next') + '</div>', true)
    $('[data-action=prev]').disabled = !pageIndex
    $('[data-action=next]').disabled = pageIndex === total-1
    $('.reader').focus({preventScroll:true})
}
async function preview() {
    if (!fields.on.checked || !form.reportValidity()) return
    const body = payload()
    previewRequest = new AbortController()
    const {signal} = previewRequest
    openDialog('Household edition', '<div class="zero" role="status">' + icon('news') +
        '<h3>Preparing the paper…</h3><p>Fetching household feeds and pictures. Your changes stay in this draft.</p></div>')
    try {
        for (let attempt = 0; attempt < 18 && !signal.aborted; attempt++) {
            const data = await request('preview', body, signal)
            if (signal.aborted) return
            if (!data.making) {
                if (!data.stories.length) throw Error('No stories matched. Check your sources and filters.')
                paper = data
                overview()
                return read(0)
            }
            await new Promise(resolve => setTimeout(resolve, 1500))
        }
        if (!signal.aborted) throw Error('The paper is still being prepared. Try again in a moment.')
    } catch (err) {
        if (!signal.aborted) openDialog('Household edition', '<div class="zero" role="alert">' +
            icon('news') + '<p>' + esc(err.message) + '</p>' + btn('preview','Try again') + '</div>')
    }
}
dialog.addEventListener('close', () => previewRequest?.abort())
dialog.addEventListener('keydown', e => {
    if (dialog.classList.contains('preview') && ['ArrowLeft','ArrowRight'].includes(e.key)) {
        e.preventDefault()
        read(pageIndex + (e.key === 'ArrowRight' ? 1 : -1))
    }
})
$('#preview').onclick = e => { e.preventDefault(); preview() }
document.addEventListener('click', e => {
    const action = e.target.closest('[data-action]')?.dataset.action
    if (action === 'preview') preview()
    if (action === 'prev') read(pageIndex-1)
    if (action === 'next') read(pageIndex+1)
    if (action === 'close') dialog.close()
    if (action === 'discard') {
        form.reset()
        phrases.forEach(input => input.redraw())
        list('f')
        list('a')
        change()
        showTab(activeTab)
        toast('Unsaved changes discarded.')
    }
})

const initial = payload().toString()
function change() {
    paper = null
    changed = payload().toString() !== initial
    document.body.classList.toggle('edited', changed)
    $('#status').classList.toggle('dirty', changed)
    $('#status').innerHTML = changed ? icon('edit') + 'Unsaved changes ' + btn('discard','Discard','','text') :
        icon('ok') + 'All changes saved'
    $('#written').hidden = changed || activeTab !== 'sections'
    if (changed) all('.content>.notice').forEach(el => el.hidden = true)
    availability()
    overview()
    updatePrompts()
}
form.addEventListener('input', e => {
    if (e.target === fields.on) {
        for (const el of all('.number input')) if (!el.validity.valid) el.value = el.defaultValue
        showTab('setup')
    }
    change()
})
form.addEventListener('invalid', e => {
    const panel = e.target.closest('.panel')
    if (panel?.hidden) showTab(panel.id.slice(6))
}, true)
form.onsubmit = () => { saving = true }
window.addEventListener('beforeunload', e => {
    if (changed && !saving) { e.preventDefault(); e.returnValue = '' }
})
window.addEventListener('pageshow', e => {
    if (e.persisted) location.reload()
})
list('f')
list('a')
fromHash()
change()
$('#tabs').hidden = false
document.body.classList.add('enhanced')
})()
