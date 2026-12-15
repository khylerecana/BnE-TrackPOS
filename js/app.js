// js/app.js
// This file runs the screens of BnE TrackPOS: login, dashboard, POS, inventory, transactions,
// employees, audit and profile. All data comes from the PHP backend through api.js.
//
// Sections: 1 Helpers | 2 Login and navigation | 3 Dashboard | 4 Inventory | 5 POS
//           6 Transactions | 7 Employees | 8 Audit | 9 Profile | 10 Customer receipt page

/* ============================================================
   1. HELPERS (small functions used everywhere)
   ============================================================ */

// The store details printed on every receipt
const STORE = {
    name: 'BnE General Merchandise',
    address: '530 Evangelista. St. Quiapo Manila',
    contact: 'Mobile 0912 345 6789'
};
const LOW_STOCK = 10;            // this many pieces or fewer = "Low stock"
const AVERAGE_SALE_GOAL = 8000;  // goal for the average sale (used by the Analytics ring)

// Short names for finding things on the page
function $id(id) {
    return document.getElementById(id);
}
function $all(selector, parent) {
    return (parent || document).querySelectorAll(selector);
}

// Makes text safe to put inside HTML (so a name like <b> cannot break the page)
function esc(text) {
    return String(text === null || text === undefined ? '' : text).replace(/[&<>"']/g, function (c) {
        return '&#' + c.charCodeAt(0) + ';';
    });
}

// 1234.5 -> ₱1,234.50
function peso(amount) {
    return '₱' + Number(amount).toLocaleString('en-PH', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
}

// The server sends times like "2026-12-11 20:31:22.5064+08". This turns that text into a Date.
function toDate(text) {
    if (text instanceof Date) {
        return text;
    }
    let fixed = String(text).replace(' ', 'T');
    fixed = fixed.replace(/(\.\d{3})\d+/, '$1');       // keep 3 digits after the seconds
    fixed = fixed.replace(/([+-]\d\d)$/, '$1:00');     // +08 -> +08:00
    return new Date(fixed);
}
const TIME_ZONE = 'Asia/Manila';
function longDate(value) {   // December 3, 2026
    return toDate(value).toLocaleDateString('en-US', { timeZone: TIME_ZONE, month: 'long', day: 'numeric', year: 'numeric' });
}
function clockTime(value) {  // 8:05 AM
    return toDate(value).toLocaleTimeString('en-US', { timeZone: TIME_ZONE, hour: 'numeric', minute: '2-digit' });
}
function fullDateTime(value) { // Fri, December 11, 2026, 8:30 PM
    return toDate(value).toLocaleString('en-US', {
        timeZone: TIME_ZONE, weekday: 'short', month: 'long', day: 'numeric', year: 'numeric', hour: 'numeric', minute: '2-digit'
    });
}

// "Mara Tolentino" -> "MT"
function initials(name) {
    const words = String(name).trim().split(/\s+/);
    let result = '';
    for (let i = 0; i < words.length && i < 2; i++) {
        result = result + words[i].charAt(0);
    }
    return result.toUpperCase();
}

// Warranty is saved in DAYS. This turns the days into easy words:
// 365 -> "1 year", 150 -> "5 months", 30 -> "1 month", 7 -> "1 week", 3 -> "3 days".
// It uses the biggest unit that fits the days exactly (1 year = 365 days, 1 month = 30 days, 1 week = 7 days).
// The PHP function warrantyLabel() in api/config/db.php follows the same rule.
function warLabel(days) {
    if (days <= 0) {
        return 'No warranty';
    }
    const units = [['year', 365], ['month', 30], ['week', 7]];
    for (let i = 0; i < units.length; i++) {
        if (days % units[i][1] === 0) {
            const count = days / units[i][1];
            return count + ' ' + units[i][0] + (count === 1 ? '' : 's');
        }
    }
    return days + (days === 1 ? ' day' : ' days');
}

// Shows a message under a form. isError = true makes it red.
function say(element, text, isError) {
    element.textContent = text;
    element.classList.toggle('error', !!isError);
    if (text) {
        toast(text, !!isError);   // the same message also shows at the top of the screen, where it is easy to see
    }
}

// A message at the TOP of the screen that tells the person if something worked or failed.
// kind: true or 'error' = red (failed), 'info' = orange (notice), anything else = green (success).
// It stays long enough to read (about 4.5 seconds plus a little per letter, errors 40% longer),
// waits while the mouse is over it, and can be closed with the x button.
function toast(text, kind) {
    text = String(text || '').trim();
    if (text === '') {
        return;
    }
    const type = (kind === true || kind === 'error') ? 'error' : (kind === 'info' ? 'info' : 'success');
    let holder = $id('toastBox');
    if (!holder) {
        holder = document.createElement('div');
        holder.id = 'toastBox';
        holder.setAttribute('aria-live', 'polite');
        document.body.appendChild(holder);
    }

    // the same message again: keep one copy and give it fresh time
    const same = Array.from(holder.children).find(function (t) { return t.dataset.text === text && t.dataset.type === type; });
    if (same) {
        same.restart();
        return;
    }

    const box = document.createElement('div');
    box.className = 'toast-msg is-' + type;
    box.dataset.text = text;
    box.dataset.type = type;
    box.setAttribute('role', type === 'error' ? 'alert' : 'status');
    const icons = { error: 'bi-x-lg', info: 'bi-exclamation-lg', success: 'bi-check-lg' };
    const titles = { error: 'Failed', info: 'Notice', success: 'Success' };
    // a ring around the icon empties while the message waits to close
    box.innerHTML = '<span class="toast-ring"><svg viewBox="0 0 48 48" aria-hidden="true"><circle class="toast-ring-track" cx="24" cy="24" r="19"></circle>' +
        '<circle class="toast-ring-fill" cx="24" cy="24" r="19"></circle></svg><i class="bi ' + icons[type] + '" aria-hidden="true"></i></span>' +
        '<div class="toast-body"><b>' + titles[type] + '</b><span>' + esc(text) + '</span></div>' +
        '<button type="button" class="toast-x" aria-label="Dismiss message">&times;</button>';
    holder.appendChild(box);

    const bar = box.querySelector('.toast-ring-fill');
    const total = Math.min(type === 'error' ? 20000 : 12000, Math.round((4500 + text.length * 55) * (type === 'error' ? 1.4 : 1)));
    let left = total;
    let startedAt = 0;
    let timer = 0;
    function run() {
        startedAt = Date.now();
        clearTimeout(timer);
        timer = setTimeout(remove, left);
        bar.style.animation = 'none';
        bar.getBoundingClientRect();
        bar.style.animation = 'toastring ' + (left / 1000) + 's linear forwards';
    }
    function pause() {   // while the mouse is over it (or it has focus) the timer waits
        clearTimeout(timer);
        left -= Date.now() - startedAt;
        bar.style.animationPlayState = 'paused';
    }
    function remove() {
        clearTimeout(timer);
        box.classList.add('is-out');
        setTimeout(function () { box.remove(); }, 250);
    }
    box.restart = function () { left = total; run(); };
    box.addEventListener('mouseenter', pause);
    box.addEventListener('mouseleave', run);
    box.addEventListener('focusin', pause);
    box.addEventListener('focusout', run);
    box.querySelector('.toast-x').addEventListener('click', remove);
    run();
}

// Bootstrap pop-ups ("modals")
function modal(id) {
    return bootstrap.Modal.getOrCreateInstance($id(id));
}
// Bootstrap shows one pop-up at a time: close one, and open the next when it has finished closing.
function swapModal(fromId, openNext) {
    const from = $id(fromId);
    if (!from.classList.contains('show')) {
        openNext();
        return;
    }
    from.addEventListener('hidden.bs.modal', openNext, { once: true });
    modal(fromId).hide();
}

// Reads a photo file and shrinks it. Calls done(dataUrl) when ready, or fail(message) when the file is not allowed.
function readPhoto(file, done, fail) {
    if (file.type !== 'image/jpeg' && file.type !== 'image/png') {
        fail('Use a JPG or PNG up to 5 MB.');
        return;
    }
    if (file.size > 5 * 1024 * 1024) {
        fail('Use a JPG or PNG up to 5 MB.');
        return;
    }
    const reader = new FileReader();
    reader.onload = function () {
        const picture = new Image();
        picture.onload = function () {
            // shrink big photos to 800 pixels so they are quick to save and load
            const scale = Math.min(1, 800 / Math.max(picture.width, picture.height));
            const canvas = document.createElement('canvas');
            canvas.width = Math.round(picture.width * scale);
            canvas.height = Math.round(picture.height * scale);
            canvas.getContext('2d').drawImage(picture, 0, 0, canvas.width, canvas.height);
            done(canvas.toDataURL(file.type, 0.85));
        };
        picture.onerror = function () { fail('Could not read that photo.'); };
        picture.src = reader.result;
    };
    reader.onerror = function () { fail('Could not read that photo.'); };
    reader.readAsDataURL(file);
}

// Saves rows of text as a CSV file (opens in Excel)
function downloadCsv(fileName, rows) {
    let text = '';
    for (let i = 0; i < rows.length; i++) {
        const cells = [];
        for (let j = 0; j < rows[i].length; j++) {
            cells.push('"' + String(rows[i][j]).replace(/"/g, '""') + '"');
        }
        text = text + cells.join(',') + '\r\n';
    }
    const link = document.createElement('a');
    link.href = URL.createObjectURL(new Blob(['\ufeff' + text], { type: 'text/csv' }));
    link.download = fileName;
    document.body.appendChild(link);
    link.click();
    link.remove();
}

// Makes a QR code picture (SVG) from a text
function qrSvg(text) {
    const levels = ['L', 'M'];  // 'L' is easier to scan; 'M' is only used if 'L' fails
    for (let i = 0; i < levels.length; i++) {
        try {
            const qr = qrcode(0, levels[i]);
            qr.addData(text);
            qr.make();
            return qr.createSvgTag({ cellSize: 3, margin: 6, scalable: true });
        } catch (error) {
            // try the next level
        }
    }
    return '';
}

// The item picture, or a gray icon when there is no photo
function photoHtml(item) {
    if (item.photo) {
        return '<img src="' + esc(item.photo) + '" alt="' + esc(item.name) + '">';
    }
    return '<i class="bi bi-image" aria-hidden="true"></i>';
}

// "rows" for the receipt lists: [['Label', 'Value', 'extra-class'], ...]
function dlRows(list) {
    let html = '';
    for (let i = 0; i < list.length; i++) {
        html = html + '<div class="' + (list[i][2] || '') + '"><dt>' + list[i][0] + '</dt><dd>' + list[i][1] + '</dd></div>';
    }
    return html;
}

// Waits a little after the last keypress before searching (so we do not search on every letter)
function delay(fn, ms) {
    let timer = null;
    return function () {
        clearTimeout(timer);
        timer = setTimeout(fn, ms);
    };
}

/* ============================================================
   2. LOGIN, LOGOUT AND NAVIGATION
   ============================================================ */

// What the app knows right now
let me = null;               // the logged-in employee
let items = [];              // all products
let transactions = [];       // all sold lines
let txPage = 1;              // the page of transactions currently loaded
let txInfo = { pages: 1, per_page: 50, total: 0, sales: 0, returned: 0 };     // the pagination info from the server
let txRequest = 0;           // the number of the last transactions request (used to ignore old responses)
let txTimer = null;          // the timer for the delayed search
let employees = [];          // all employees (admin)
let report = null;           // the dashboard numbers
let nextOrderNo = 1001;

function isAdmin() {
    return me !== null && me.role === 'Admin';
}

const landing = $id('landing');
const loading = $id('loading');
const login = $id('login');
const dashboard = $id('dashboard');
const reduceMotion = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
function time(ms) {
    return reduceMotion ? 1 : ms;
}

// Slides the next screen in over the current one, then makes it the active screen
async function transition(from, to, keyframes, options) {
    to.classList.add('entering');
    const animation = to.animate(keyframes, Object.assign({}, options, { fill: 'both' }));
    await animation.finished;
    from.classList.remove('active');
    to.classList.add('active');
    to.classList.remove('entering');
    animation.cancel();
}
// The zig-zag "torn receipt" edge used between the landing and loading screens
function receiptEdge(y) {
    const points = ['0% 0%', '100% 0%'];
    for (let i = 20; i >= 0; i--) {
        points.push((i * 5) + '% ' + (y + (i % 2 ? 4 : 0)) + '%');
    }
    return 'polygon(' + points.join(',') + ')';
}
const circleReveal = [{ clipPath: 'circle(0% at 50% 45%)' }, { clipPath: 'circle(150% at 50% 45%)' }];

// Start button: landing -> loading -> login
let started = false;
$id('startBtn').addEventListener('click', async function () {
    if (started) {
        return;
    }
    started = true;
    const fill = $id('loaderFill').animate(
        [{ clipPath: 'inset(100% 0 0 0)' }, { clipPath: 'inset(0 0 0 0)' }],
        { duration: time(2400), easing: 'ease-in-out', fill: 'forwards' }
    );
    await transition(landing, loading, [{ clipPath: receiptEdge(-5) }, { clipPath: receiptEdge(105) }],
        { duration: time(900), easing: 'steps(18, end)' });
    await fill.finished;
    await transition(loading, login, circleReveal, { duration: time(800), easing: 'cubic-bezier(.7, 0, .3, 1)' });
});

// Admin / Cashier tabs
$all('.role-tab').forEach(function (tab) {
    tab.addEventListener('click', function () {
        $all('.role-tab').forEach(function (t) { t.setAttribute('aria-selected', t === tab); });
        $id('cashierForm').hidden = tab.dataset.role !== 'cashier';
        $id('adminForm').hidden = tab.dataset.role !== 'admin';
    });
});

// Show / Hide password buttons
function setupShowButton(button, input) {
    button.addEventListener('click', function () {
        const hidden = input.type === 'password';
        input.type = hidden ? 'text' : 'password';
        button.textContent = hidden ? 'Hide' : 'Show';
    });
}
setupShowButton($id('togglePin'), $id('pin'));
setupShowButton($id('togglePass'), $id('adminPass'));
setupShowButton($id('toggleEmpPin'), $id('empPin'));
setupShowButton($id('toggleEmpOld'), $id('empOld'));
$all('.login-link').forEach(function (link) {
    link.addEventListener('click', function (event) { event.preventDefault(); });
});

// Sends the ID and password to the server
let databaseRetryHandler = null;
let databaseRetryRequested = false;
const databaseConnectionModal = $id('databaseConnectionModal');

databaseConnectionModal.addEventListener('hidden.bs.modal', function () {
    const retry = databaseRetryRequested ? databaseRetryHandler : null;
    databaseRetryHandler = null;
    databaseRetryRequested = false;
    if (retry) {
        retry();
    }
});

$id('databaseConnectionRetry').addEventListener('click', function () {
    databaseRetryRequested = true;
    modal('databaseConnectionModal').hide();
});

let credentialErrorFocus = null;
$id('credentialErrorModal').addEventListener('hidden.bs.modal', function () {
    if (credentialErrorFocus) {
        credentialErrorFocus.focus();
        credentialErrorFocus = null;
    }
});
$id('credentialErrorReview').addEventListener('click', function () {
    modal('credentialErrorModal').hide();
});

function showDatabaseConnectionDialog(retry) {
    databaseRetryHandler = retry;
    databaseRetryRequested = false;
    modal('databaseConnectionModal').show();
}

async function tryLogin(role, idBox, passBox, message) {
    const id = idBox.value.trim();
    const password = passBox.value;
    if (id === '') {
        say(message, role === 'Admin' ? 'Enter your Admin ID.' : 'Enter your Employee ID.', true);
        return;
    }
    if (password === '') {
        say(message, 'Enter your password (8 characters).', true);
        return;
    }
    try {
        const answer = await api.login(id, password, role);
        say(message, role === 'Admin' ? 'Logged in.' : 'Shift started.', false);
        await startApp(answer.user);
    } catch (error) {
        if (error.code === 'DATABASE_UNAVAILABLE') {
            showDatabaseConnectionDialog(function () {
                tryLogin(role, idBox, passBox, message);
            });
            return;
        }
        if (error.code === 'INVALID_CREDENTIALS') {
            credentialErrorFocus = idBox;
            modal('credentialErrorModal').show();
            return;
        }
        say(message, error.message, true);
    }
}
$id('cashierForm').addEventListener('submit', function (event) {
    event.preventDefault();
    tryLogin('Cashier', $id('cashierId'), $id('pin'), $id('cashierMsg'));
});
$id('adminForm').addEventListener('submit', function (event) {
    event.preventDefault();
    tryLogin('Admin', $id('adminUser'), $id('adminPass'), $id('adminMsg'));
});

// Fills the user card at the bottom of the sidebar
function paintUser() {
    const avatar = document.querySelector('#sidebar .avatar');
    avatar.innerHTML = me.photo ? '<img src="' + esc(me.photo) + '" alt="">' : esc(initials(me.name));
    document.querySelector('#sidebar .user-name').textContent = me.name;
    document.querySelector('#sidebar .user-meta').textContent = me.id + ' - ' + me.role;
}

// After a successful login: remember the user, load the data and open the dashboard
async function startApp(user, restoreView) {
    me = {
        id: user.employee_id, name: user.full_name, role: user.role, phone: user.phone || '',
        photo: user.photo_url, created: user.created_at
    };
    window.USER_ROLE = me.role.toLowerCase();
    document.body.classList.toggle('role-admin', isAdmin());
    document.body.classList.toggle('role-cashier', !isAdmin());
    document.querySelector('.tx-sub').textContent = isAdmin() ? 'Every sale, newest first' : 'Your sales only, newest first';
    renderHelpCenter(me.role);
    paintUser();
    cart = [];
    heldNo = null;
    held = loadHeldOrders();
    // orders held before this update have no number yet
    held.forEach(function (order) {
        if (!order.no) {
            order.no = nextHoldNo();
            saveHeldOrders();
        }
    });
    let savedView = 'dashboard';
    if (restoreView) {
        const storedView = localStorage.getItem('bneLastView');
        if (storedView && VIEWS && VIEWS[storedView]) {
            savedView = storedView;
        }
    } else if (!isAdmin()) {
        savedView = 'pos';   // a cashier starting a shift opens on the POS (admins open on the dashboard)
    }
    const opened = showView(savedView);
    login.classList.remove('active');
    document.body.classList.remove('session-checking');
    dashboard.classList.add('active');
    if (!restoreView) {
        opened.then(showWelcome);   // welcome pop up: only on a real login, not on a page refresh
    }
}

// ----- Welcome pop up (greeting, what is pending, daily reminders) -----
// Edit these lines to change the daily reminders.
const DAILY_REMINDERS = {
    admin: [
        'Check the Audit page for any failed changes from yesterday.',
        'Review dead stock and set clearance prices where needed.',
        'Make sure every cashier logged out of yesterday’s shift.'
    ],
    cashier: [
        'Count the cash drawer before the first sale.',
        'Check the GCash reference number before you finalize a GCash sale.',
        'Check the warranty date before accepting any return.'
    ]
};
function pendingItems() {
    const list = [];
    let out = 0;
    let low = 0;
    for (let i = 0; i < items.length; i++) {
        if (items[i].stock === 0) {
            out++;
        } else if (items[i].stock <= LOW_STOCK) {
            low++;
        }
    }
    if (out > 0) {
        list.push({ icon: 'bi-x-octagon-fill', view: 'inventory', cta: 'Open Inventory', text: out + (out === 1 ? ' item is' : ' items are') + ' out of stock.' });
    }
    if (low > 0) {
        list.push({ icon: 'bi-bell-fill', view: 'inventory', cta: 'Open Inventory', text: low + (low === 1 ? ' item is' : ' items are') + ' low on stock.' });
    }
    if (held.length > 0) {
        list.push({ icon: 'bi-pause-circle-fill', view: 'pos', cta: 'Open POS', text: held.length + (held.length === 1 ? ' held order is' : ' held orders are') + ' waiting to be recalled.' });
    }
    if (isAdmin()) {
        const cutoff = new Date();
        cutoff.setMonth(cutoff.getMonth() - 3);
        let dead = 0;
        for (let i = 0; i < items.length; i++) {
            const last = lastSale(items[i]);
            if (items[i].stock > 0 && (last === null || last < cutoff)) {
                dead++;
            }
        }
        if (dead > 0) {
            list.push({ icon: 'bi-box-seam-fill', view: 'dashboard', cta: 'See dead stock', text: dead + (dead === 1 ? ' item has' : ' items have') + ' not sold in the last 3 months.' });
        }
    }
    return list;
}
function showWelcome() {
    if (me === null) {
        return;
    }
    const hour = new Date().getHours();
    const greeting = hour < 12 ? 'Good morning' : (hour < 18 ? 'Good afternoon' : 'Good evening');
    const first = me.name.trim().split(/\s+/)[0];
    const today = new Date().toLocaleDateString('en-US', { weekday: 'long', month: 'long', day: 'numeric', year: 'numeric' });
    $id('wlTitle').textContent = greeting + ', ' + first + '!';
    $id('wlSub').textContent = me.role + ' · ' + today;

    let html = '';
    pendingItems().forEach(function (item) {
        html = html + '<li class="wl-item"><i class="bi ' + item.icon + '" aria-hidden="true"></i><span>' + esc(item.text) +
            '</span><button type="button" class="wl-go" data-view="' + item.view + '">' + esc(item.cta) + '</button></li>';
    });
    $id('wlPending').innerHTML = html || '<li class="wl-empty">Nothing pending right now. You’re all caught up.</li>';

    html = '';
    DAILY_REMINDERS[isAdmin() ? 'admin' : 'cashier'].forEach(function (line) {
        html = html + '<li class="wl-item"><i class="bi bi-check2-circle" aria-hidden="true"></i><span>' + esc(line) + '</span></li>';
    });
    $id('wlDaily').innerHTML = html;
    modal('welcomeModal').show();
}
$id('wlPending').addEventListener('click', function (event) {
    const go = event.target.closest('.wl-go');
    if (!go) {
        return;
    }
    modal('welcomeModal').hide();
    showView(go.dataset.view);
});
$id('welcomeModal').addEventListener('shown.bs.modal', function () { $id('wlStart').focus(); });

// Back to the login screen (also used when the session ends)
function clearAfterLogout() {
    me = null;
    window.USER_ROLE = null;
    items = [];
    transactions = [];
    employees = [];
    report = null;
    cart = [];
    localStorage.removeItem('bneLastView');
    $id('cashierId').value = '';
    $id('pin').value = '';
    $id('adminUser').value = '';
    $id('adminPass').value = '';
    say($id('cashierMsg'), '', false);
    say($id('adminMsg'), '', false);
    $all('.modal.show').forEach(function (m) { modal(m.id).hide(); });
}
$id('logoutBtn').addEventListener('click', async function () {
    try {
        await api.logout();
    } catch (error) {
    }
    setNav(false);
    clearAfterLogout();
    await transition(dashboard, login, circleReveal, { duration: time(800), easing: 'cubic-bezier(.7, 0, .3, 1)' });
    dashboard.scrollTop = 0;
    toast('You have been logged out.');
});

window.addEventListener('pagehide', function () {
    if (typeof currentUser !== 'undefined' && currentUser && navigator.sendBeacon) {
        navigator.sendBeacon('api/auth/logout.php');
    }
});
// The server says we are not logged in any more
onSessionEnded = function () {
    if (me === null) {
        return;
    }
    toast('Your session ended. Please log in again.', true);
    clearAfterLogout();
    dashboard.classList.remove('active');
    login.classList.add('active');
};

// ----- Sidebar and views -----
const VIEWS = {
    dashboard: $id('viewDashboard'), pos: $id('viewPos'), inventory: $id('viewInventory'),
    employee: $id('viewEmployee'), transaction: $id('viewTransaction'), audit: $id('viewAudit'),
    help: $id('viewHelp'), profile: $id('viewProfile')
};
let lastView = 'dashboard';   // where the POS "back" button returns to

function setNav(open) {
    dashboard.classList.toggle('nav-open', open);
    $id('menuBtn').setAttribute('aria-expanded', open);
    $id('menuBtn').setAttribute('aria-label', open ? 'Close menu' : 'Open menu');
}
$id('menuBtn').addEventListener('click', function () { setNav(!dashboard.classList.contains('nav-open')); });
$id('scrim').addEventListener('click', function () { setNav(false); });
document.addEventListener('keydown', function (event) {
    if (event.key === 'Escape') {
        setNav(false);
    }
});

// Opens one page (view) and hides the others
async function showView(name) {
    if ((name === 'employee' || name === 'audit') && !isAdmin()) {
        return; // cashiers cannot open admin pages
    }
    localStorage.setItem('bneLastView', name);
    for (const key in VIEWS) {
        VIEWS[key].hidden = (key !== name);
    }
    $all('.nav-item').forEach(function (link) {
        link.classList.toggle('active', link.dataset.view === name);
        if (link.dataset.view === name) {
            link.setAttribute('aria-current', 'page');
        } else {
            link.removeAttribute('aria-current');
        }
    });
    $id('profileBtn').toggleAttribute('aria-current', name === 'profile');
    dashboard.classList.toggle('pos-mode', name === 'pos');
    dashboard.scrollTop = 0;
    if (name !== 'pos' && name !== 'profile') {
        lastView = name;
    }

    // Load fresh data for the page, then draw it
    try {
        if (name === 'dashboard') {
            await loadDashboardData();
        } else if (name === 'pos' || name === 'inventory') {
            await loadItems();
        } else if (name === 'transaction') {
            await loadTransactions();
        } else if (name === 'employee') {
            await loadEmployees();
        } else if (name === 'audit') {
            await loadAudits();
        }
    } catch (error) {
        toast(error.message, true);
    }
    if (name === 'pos') {
        openPos();
    }
    if (name === 'profile') {
        fillProfile();
    }
}
$all('.nav-item').forEach(function (link) {
    link.addEventListener('click', function (event) {
        event.preventDefault();
        setNav(false);
        showView(link.dataset.view);
    });
});
$id('posBack').addEventListener('click', function () { showView(lastView); });
$id('profileBtn').addEventListener('click', function () {
    setNav(false);
    showView('profile');
});

/* ============================================================
   3. DASHBOARD
   ============================================================ */

// ----- Loading data from the server, then redrawing the pages -----
let lastSync = Date.now();

async function loadItems() {
    const answer = await api.getItems();
    items = answer.data;
    nextOrderNo = answer.next_order_no;
    lastSync = Date.now();
    drawEverything();
}
function setTransactions(answer) { // updates the transactions and pagination info
    transactions = answer.data;
    txInfo = answer;
    txPage = answer.page;
}
async function loadTransactions() { // loads the transactions for the current page and search term
    const mine = ++txRequest;
    const answer = await api.getTransactions(txPage, $id('txSearch').value.trim());
    if (mine !== txRequest) {
        return;   // a newer request replaced this one
    }
    setTransactions(answer);
    drawEverything();
}
function goToPage(page) { // called when the user clicks a page number
    txPage = Math.min(Math.max(1, page || 1), txInfo.pages);
    loadTransactions().catch(function (error) { toast(error.message, true); });
}

async function loadReport() {
    const answer = await api.getReport();
    report = answer.data;
    drawEverything();
}
async function loadDashboardData() {
    const answers = await Promise.all([
        api.getItems(),
        api.getTransactions(txPage, $id('txSearch').value.trim()),
        api.getReport()
    ]);
    items = answers[0].data;
    nextOrderNo = answers[0].next_order_no;
    setTransactions(answers[1]);
    report = answers[2].data;
    lastSync = Date.now();
    drawEverything();
}
$all('[data-shortcut="export-report"]').forEach(function (button) {
    button.addEventListener('click', function () {
        if (report === null) {
            toast('Dashboard report is not ready yet.', true);
            return;
        }
        const rows = [
            ['Dashboard report', 'Value'],
            ['Generated', new Date().toLocaleString('en-PH')],
            ['Products', report.products],
            ['Transactions today', report.today.count],
            ['Income today', report.today.income],
            ['Transactions this month', report.month.count],
            ['Income this month', report.month.income],
            ['Sales count this month', report.sales_count],
            ['Last month income', report.last_month_income],
            [],
            ['Month', 'Income']
        ];
        (report.monthly || []).forEach(function (income, index) {
            rows.push([new Date(2000, index, 1).toLocaleString('en-US', { month: 'long' }), income]);
        });
        rows.push([], ['Item demand', 'Units', 'Orders', 'Revenue', 'Returned lines', 'Returned units']);
        (report.demand || []).forEach(function (item) {
            rows.push([item.name, item.units, item.orders, item.revenue, item.ret_count, item.ret_units]);
        });
        downloadCsv('bne-dashboard-report-' + new Date().toISOString().slice(0, 10) + '.csv', rows);
    });
});
// Redraws every page that uses items, transactions or the report
function drawEverything() {
    if (me === null) {
        return;
    }
    renderStats();
    renderAnalytics();
    renderDemand();
    renderDeadStock();
    renderLowStock();
    renderInventory();
    renderPosProducts();
    renderCart();
    renderTransactions();
}

// Today / this month stat cards
function renderStats() {
    if (report === null) {
        return;
    }
    const admin = isAdmin();
    function count(n) {
        return n + (n === 1 ? ' transaction' : ' transactions');
    }
    const cards = [
        { label: 'Total Number of Products', value: report.products.toLocaleString('en-PH'), note: 'products in the inventory' },
        { label: admin ? 'Today’s Income' : 'My Sales Today', value: peso(report.today.income), note: count(report.today.count) + ' today' },
        { label: admin ? 'Monthly Income Revenue' : 'My Sales This Month', value: peso(report.month.income), note: count(report.month.count) + ' this month' }
    ];
    let html = '';
    for (let i = 0; i < cards.length; i++) {
        html = html + '<div class="col"><article class="stat"><h2>' + cards[i].label + '</h2><p class="num">' +
            cards[i].value + '</p><p class="delta">' + cards[i].note + '</p></article></div>';
    }
    $id('stats').innerHTML = html;
}

// Sales history chart + the two rings (admin only)
let salesChart = null;
function renderAnalytics() {
    if (report === null || !isAdmin()) {
        return;
    }
    // Average sale = this month's income divided by the number of sales
    let average = 0;
    if (report.sales_count > 0) {
        average = report.month.income / report.sales_count;
    }
    const compact = new Intl.NumberFormat('en-PH', { notation: 'compact', maximumFractionDigits: 1 });
    $id('ringAvg').style.setProperty('--v', Math.min(100, average / AVERAGE_SALE_GOAL * 100));
    document.querySelector('#ringAvg .ring-label').textContent = '₱' + compact.format(average);
    $id('avgText').textContent = peso(average);
    $id('avgNote').textContent = 'The average amount a customer spends per sale (' + peso(report.month.income) + ' ÷ ' +
        report.sales_count + ' sales this month). Use it to see if customers buy more or less per visit. Goal: ' + peso(AVERAGE_SALE_GOAL) + '.';

    // Performance = this month compared with last month
    let performance = 0;
    if (report.last_month_income > 0) {
        performance = Math.min(100, Math.round(report.month.income / report.last_month_income * 100));
    } else if (report.month.income > 0) {
        performance = 100;
    }
    let label = 'Slow';
    if (performance >= 75) {
        label = 'Strong';
    } else if (performance >= 40) {
        label = 'Steady';
    }
    $id('ringPerf').style.setProperty('--v', performance);
    $id('perfText').textContent = label + ' (' + peso(report.month.income) + ' this month, ' + peso(report.last_month_income) + ' last month)';

    // Line chart of the sales of every month
    const ink = '#361929';
    const tick = { color: ink, font: { family: 'Inter', size: 11 } };
    if (salesChart) {
        salesChart.destroy();
    }
    salesChart = new Chart($id('salesChart'), {
        type: 'line',
        data: {
            labels: ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'],
            datasets: [{
                data: report.monthly, borderColor: ink, borderWidth: 3, tension: 0.42, fill: true,
                pointRadius: 0, pointHoverRadius: 5, pointHoverBackgroundColor: '#D57600', pointHoverBorderColor: ink,
                backgroundColor: 'rgba(138, 77, 12, 0.25)'
            }]
        },
        options: {
            maintainAspectRatio: false,
            animation: reduceMotion ? false : { duration: 900 },
            interaction: { mode: 'index', intersect: false },
            plugins: { legend: { display: false }, tooltip: { displayColors: false, callbacks: { label: function (c) { return peso(c.parsed.y); } } } },
            scales: {
                x: { grid: { display: false }, ticks: tick },
                y: {
                    min: 0, border: { display: false }, grid: { color: '#E2D9D4' },
                    ticks: { color: ink, font: { family: 'Inter', size: 11 }, callback: function (v) { return '₱' + v.toLocaleString('en-PH'); } }
                }
            }
        }
    });
}

// ----- Seasonal demand: the best, middle and least seller of this month -----
function findItem(itemId) {
    for (let i = 0; i < items.length; i++) {
        if (items[i].item_id === itemId) {
            return items[i];
        }
    }
    return null;
}
function lastSale(item) {   // Date of the last sale, or null if it never sold
    if (!item || !item.lastSold) {
        return null;
    }
    return toDate(item.lastSold);
}
function stockStatus(item) {   // [text, css class]
    if (item.stock === 0) {
        return ['Out of stock', 'out'];
    }
    if (item.stock <= LOW_STOCK) {
        return ['Low stock', 'low'];
    }
    return ['In stock', 'ok'];
}
function pcs(n) {
    return n === 1 ? 'pc' : 'pcs';
}

function renderDemand() {
    if (report === null) {
        return;
    }
    const box = $id('demandList');
    const now = new Date();
    const monthName = now.toLocaleDateString('en-US', { month: 'long', year: 'numeric' });

    // remember which product cards the user opened
    const opened = {};
    box.querySelectorAll('details[open]').forEach(function (d) { opened[d.dataset.name] = true; });

    // products that sold this month, best seller first
    const list = [];
    for (let i = 0; i < report.demand.length; i++) {
        if (report.demand[i].units > 0) {
            list.push(report.demand[i]);
        }
    }
    list.sort(function (a, b) { return b.units - a.units; });
    if (list.length === 0) {
        box.innerHTML = '<p class="dead-sub demand-note">No sales recorded in ' + monthName + ' yet.</p>';
        return;
    }
    let totalUnits = 0;
    for (let i = 0; i < list.length; i++) {
        totalUnits = totalUnits + list[i].units;
    }
    const topUnits = list[0].units;

    // one product per level
    const picks = [['top', list[0]]];
    if (list.length >= 3) {
        picks.push(['moderate', list[Math.floor(list.length / 2)]]);
    }
    if (list.length >= 2) {
        picks.push(['least', list[list.length - 1]]);
    }
    const levels = {
        top: { label: 'Top selling', chip: 'High demand' },
        moderate: { label: 'Moderate selling', chip: 'Good turnover' },
        least: { label: 'Least selling', chip: 'Low interest' }
    };

    function fact(title, value, access) {
        return '<div' + (access ? ' data-access="' + access + '"' : '') + '><dt>' + title + '</dt><dd>' + value + '</dd></div>';
    }
    function card(r) {
        const item = findItem(r.item_id);
        const last = lastSale(item);
        const percent = Math.round(r.units / topUnits * 100);
        const perDay = r.units / now.getDate();
        let facts = '';
        if (item) {
            facts = fact('Equipment ID', item.eqm + ' | ' + item.tierId) + fact('Category', item.cat) +
                fact('Price', item.disc ? peso(item.price * (1 - item.disc / 100)) + ' <s>' + peso(item.price) + '</s> (' + item.disc + '% off)' : peso(item.price));
        }
        facts = facts + fact('Sold this month', r.units + ' ' + pcs(r.units) + ' (' + Math.round(r.units / totalUnits * 100) + '% of all units)') +
            fact('Orders', r.orders) + fact('Revenue', peso(r.revenue), 'admin') +
            fact('Returns', r.ret_count ? r.ret_count + ' (' + r.ret_units + ' ' + pcs(r.ret_units) + ', not counted)' : 'No returns');
        if (item) {
            const st = stockStatus(item);
            facts = facts + fact('Stock left', item.stock + ' pcs <span class="inv-status ' + st[1] + '">' + st[0] + '</span>') +
                fact('Stock lasts', perDay > 0 ? 'About ' + Math.floor(item.stock / perDay) + ' days at this month’s pace' : '-') +
                fact('Last sale', last ? longDate(last) : '-') +
                fact('Warranty', item.warranty ? warLabel(item.warranty) : 'None') +
                fact('Wholesale', item.wsMin ? peso(item.wsPrice) + ' each from ' + item.wsMin + ' pcs' : 'None');
        } else {
            facts = facts + fact('Stock left', 'Removed from inventory');
        }
        return '<details class="demand-item" data-name="' + esc(r.name) + '"' + (opened[r.name] ? ' open' : '') + '>' +
            '<summary><span class="demand-name"><strong>' + esc(r.name) + '</strong>' + (item ? '<small>Model #: ' + esc(item.model) + '</small>' : '') + '</span>' +
            '<span class="demand-units"><b>' + r.units + ' ' + pcs(r.units) + '</b><small class="demand-ret' + (r.ret_count ? ' has' : '') + '">' +
            (r.ret_count ? r.ret_count + (r.ret_count === 1 ? ' return' : ' returns') : 'No returns') + '</small></span>' +
            '<i class="bi bi-chevron-down demand-caret" aria-hidden="true"></i>' +
            '<span class="demand-bar" role="img" aria-label="' + percent + '% of the top seller"><i style="--w:' + percent + '%"></i></span></summary>' +
            '<dl class="demand-facts">' + facts + '</dl></details>';
    }

    let html = '<p class="dead-sub demand-note">' + monthName + ': ' + totalUnits + ' units sold across ' + list.length +
        (list.length === 1 ? ' product' : ' products') + '. Click a product for details.</p>';
    for (let i = 0; i < picks.length; i++) {
        const level = picks[i][0];
        html = html + '<div class="demand-row ' + level + '"><div class="demand-pct"><h3>' + levels[level].label +
            '</h3><span class="demand-chip">' + levels[level].chip + '</span></div>' + card(picks[i][1]) + '</div>';
    }
    box.innerHTML = html;
}

// ----- Dead stock: in stock, but no sale in the last 3 months -----
// The longer an item sat unsold, the bigger the suggested discount. Lots of stock adds 10 more.
function suggestDiscount(item) {
    const last = lastSale(item);
    let months = 99;   // never sold = the oldest
    if (last) {
        months = (Date.now() - last.getTime()) / (30 * 86400000);
    }
    let percent = 10;
    if (months >= 6) {
        percent = 30;
    } else if (months >= 4.5) {
        percent = 20;
    }
    if (item.stock >= 50) {
        percent = percent + 10;
    }
    return Math.min(percent, 50);
}
function renderDeadStock() {
    if (!isAdmin()) {
        return;
    }
    const cutoff = new Date();
    cutoff.setMonth(cutoff.getMonth() - 3);
    const dead = [];
    for (let i = 0; i < items.length; i++) {
        const last = lastSale(items[i]);
        if (items[i].stock > 0 && (last === null || last < cutoff)) {
            dead.push(items[i]);
        }
    }
    $id('deadCount').textContent = dead.length ? dead.length + (dead.length === 1 ? ' item' : ' items') : 'None';
    if (dead.length === 0) {
        $id('deadRows').innerHTML = '<tr><td colspan="7" class="dead-empty">No dead stock. Every item in stock sold within the last 3 months.</td></tr>';
        return;
    }
    let html = '';
    for (let i = 0; i < dead.length; i++) {
        const item = dead[i];
        const last = lastSale(item);
        const suggested = suggestDiscount(item);
        html = html + '<tr><td><strong>' + esc(item.name) + '</strong><small>Model #: ' + esc(item.model) + '</small><small>' + item.eqm + '</small></td>' +
            '<td>' + item.stock + ' pcs</td>' + // price, last sale, suggested clearance, current clearance, button
            '<td>' + (item.disc ? '<s>' + peso(item.price) + '</s>' : peso(item.price)) + '</td>' +
            '<td>' + (last ? longDate(last) + '<span class="dead-ago">' + Math.floor((Date.now() - last.getTime()) / 86400000) + ' days ago</span>' : '<span class="dead-none">No sales recorded</span>') + '</td>' +
            '<td><strong>' + peso(item.price * (1 - suggested / 100)) + '</strong> <span class="inv-status off">' + suggested + '% off</span></td>' +
            '<td>' + (item.disc ? '<strong>' + peso(item.price * (1 - item.disc / 100)) + '</strong> <span class="inv-status ok">' + item.disc + '% off</span>' : '<span class="dead-none">Not set</span>') + '</td>' +
            '<td class="text-end"><button type="button" class="btn inv-btn-line btn-sm" data-dead="' + item.item_id + '">' + (item.disc ? 'Change' : 'Set') + ' clearance price</button></td></tr>';
    }
    $id('deadRows').innerHTML = html;
}

// Clearance price pop-up
let deadItem = null;
function showDeadPreview() {
    const percent = Number($id('deadPct').value || 0);
    $id('deadResult').innerHTML = 'New price: <strong>' + peso(deadItem.price * (1 - percent / 100)) + '</strong>' +
        (percent ? ' (saves ' + peso(deadItem.price * percent / 100) + ')' : '');
}
$id('deadRows').addEventListener('click', function (event) {
    const button = event.target.closest('[data-dead]');
    if (!button) {
        return;
    }
    deadItem = findItem(Number(button.dataset.dead));
    const suggested = suggestDiscount(deadItem);
    $id('deadSuggestBtn').dataset.pct = suggested;
    $id('deadSuggestBtn').textContent = 'Suggested ' + suggested + '%';
    $id('deadItemInfo').textContent = deadItem.name + ', ' + peso(deadItem.price) + ', ' + deadItem.stock + ' pcs in stock. Suggested: ' +
        suggested + '% off (' + peso(deadItem.price * (1 - suggested / 100)) + ').';
    $id('deadPct').value = deadItem.disc || suggested;
    say($id('deadMsg'), '', false);
    showDeadPreview();
    modal('deadModal').show();
});
$id('deadQuick').addEventListener('click', function (event) {
    const button = event.target.closest('button');
    if (button) {
        $id('deadPct').value = button.dataset.pct;
        showDeadPreview();
    }
});
$id('deadPct').addEventListener('input', showDeadPreview);
$id('deadForm').addEventListener('submit', async function (event) {
    event.preventDefault();
    try {
        await api.editItem({ item_id: deadItem.item_id, clearance: $id('deadPct').value });
        modal('deadModal').hide();
        toast('Clearance price saved.');
        await loadItems();
    } catch (error) {
        say($id('deadMsg'), error.message, true);
    }
});

// ----- Low stock alerts (the bell) -----
// Clicking an alert opens that product's details. The alert stays until the item is restocked.
function renderLowStock() {
    const low = [];
    for (let i = 0; i < items.length; i++) {
        if (items[i].stock <= LOW_STOCK) {
            low.push(items[i]);
        }
    }
    low.sort(function (a, b) { return a.stock - b.stock; });   // out of stock first

    $id('alertBadge').hidden = low.length === 0;
    $id('alertBadge').textContent = low.length;
    let html = '<h6 class="dropdown-header">Low stock alerts</h6>';
    if (low.length === 0) {
        html = html + '<p class="alert-none">No low stock items.</p>';
    } else {
        html = html + '<p class="alert-hint">Click an alert to view the product.</p>';
    }
    for (let i = 0; i < low.length; i++) {
        const st = stockStatus(low[i]);
        html = html + '<button type="button" class="dropdown-item alert-row" data-alert="' + low[i].eqm + '"><span><strong>' + esc(low[i].name) +
            '</strong><small>Model #: ' + esc(low[i].model) + ' · ' + low[i].eqm + '</small></span><span class="inv-status ' + st[1] + '">' +
            (low[i].stock === 0 ? 'Out of stock' : low[i].stock + ' pcs left') + '</span></button>';
    }
    $id('alertMenu').innerHTML = html;
}
$id('alertMenu').addEventListener('click', async function (event) {
    const row = event.target.closest('[data-alert]');
    if (!row) {
        return;
    }
    const found = items.find(function (item) { return item.eqm === row.dataset.alert; });
    if (found) {
        await viewProduct(found.item_id);
    }
});

/* ============================================================
   4. INVENTORY
   ============================================================ */

let invFilter = 'All';
let invStockFilter = 'All';
let current = null;       // the item open in the details pop-up
let editing = null;       // the item being edited (null = adding a new one)
let newPhoto = '';        // the photo chosen in the form
let photoChanged = false;

function badges(item) {
    const st = stockStatus(item);
    return '<span class="inv-status ' + st[1] + '">' + st[0] + '</span>';
}

function priceView(item, filter, className) {
    const prices = [];
    if (filter !== 'Wholesale') {
        prices.push('<span><small>Retail</small><b>' + peso(item.price) + '</b></span>');
    }
    if (filter !== 'Retail') {
        prices.push('<span><small>Wholesale</small><b>' + peso(item.wsPrice) + '</b></span>');
    }
    return '<span class="price-view ' + className + '">' + prices.join('') + '</span>';
}

function renderInventory() {
    // the three stat cards
    let low = 0;
    let out = 0;
    for (let i = 0; i < items.length; i++) {
        if (items[i].stock === 0) {
            out++;
        } else if (items[i].stock <= LOW_STOCK) {
            low++;
        }
    }
    const stats = [
        ['Total products', items.length, '', 'All'],
        ['Low stock', low, 'warn', 'Low stock'],
        ['Out of stock', out, 'bad', 'Out of stock']
    ];
    let html = '';
    for (let i = 0; i < stats.length; i++) {
        html = html + '<div class="col"><button type="button" class="inv-stat" data-stock-filter="' +
            stats[i][3] + '" aria-pressed="' + (invStockFilter === stats[i][3]) + '">' +
            '<p>' + stats[i][0] + '</p><strong class="' + stats[i][2] + '">' + stats[i][1] + '</strong></button></div>';
    }
    $id('invStats').innerHTML = html;

    // the product cards
    html = '';
    const search = $id('invSearch').value.trim().toLowerCase();
    const sorted = items.slice().sort(function (a, b) {   // A to Z by product name
        return a.name.localeCompare(b.name, undefined, { sensitivity: 'base', numeric: true });
    });
    for (let i = 0; i < sorted.length; i++) {
        const item = sorted[i];
        if (invStockFilter === 'Low stock' && (item.stock === 0 || item.stock > LOW_STOCK)) {
            continue;
        }
        if (invStockFilter === 'Out of stock' && item.stock !== 0) {
            continue;
        }
        // skip items that do not match the search box (name, model, equipment ID, tier ID)
        const words = (item.name + ' ' + item.model + ' ' + item.eqm + ' ' + (item.tierId || '')).toLowerCase();
        if (search !== '' && words.indexOf(search) === -1) {
            continue;
        }
        html = html + '<div class="col"><article class="inv-card"><div class="inv-photo">' + photoHtml(item) +
            (item.disc ? '<span class="inv-off">' + item.disc + '% off</span>' : '') + '</div><div class="inv-info">' +
            '<div class="d-flex justify-content-between gap-2">' + badges(item) + '</div><h2>' + esc(item.name) + '</h2>' +
            '<p class="inv-sku">' + item.eqm + ' | ' + item.tierId + '</p><p class="inv-hint inv-model">Model #: ' + esc(item.model) + '</p>' +
            priceView(item, invFilter, 'inv-price') + '<p class="inv-hint">Stock: ' + item.stock + ' pcs</p>' +
            (item.wsMin ? '<p class="inv-hint">Wholesale ' + peso(item.wsPrice) + ' each from ' + item.wsMin + ' pcs</p>' : '') +
            '<button type="button" class="btn inv-btn-line w-100" data-id="' + item.item_id + '"' +
            (invStockFilter !== 'All' && isAdmin() ? ' data-edit-item="true">Edit item' : '>View details') +
            '</button></div></article></div>';
    }
    if (html === '') {
        html = '<p class="col-12">No items found.</p>';
    }
    $id('invGrid').innerHTML = html;
}

$id('invStats').addEventListener('click', function (event) {
    const stat = event.target.closest('[data-stock-filter]');
    if (!stat) {
        return;
    }
    invStockFilter = stat.dataset.stockFilter;
    $id('invSearch').value = '';
    renderInventory();
});

// Price display pills (All / Retail / Wholesale)
$id('invPills').addEventListener('click', function (event) {
    const pill = event.target.closest('[data-price]');
    if (!pill) {
        return;
    }
    invFilter = pill.dataset.price;
    $all('button', $id('invPills')).forEach(function (b) { b.setAttribute('aria-pressed', b === pill); });
    renderInventory();
});

$id('invSearch').addEventListener('input', renderInventory); // re-filter as the user types

// "Synced N seconds ago" and a quiet refresh every 30 seconds
setInterval(function () {
    if (me === null) {
        return;
    }
    const seconds = Math.floor((Date.now() - lastSync) / 1000);
    $id('invSync').textContent = seconds;
    const onItemPage = !VIEWS.inventory.hidden || !VIEWS.pos.hidden;
    if (seconds >= 30 && onItemPage && !document.querySelector('.modal.show')) {
        loadItems().catch(function () { });
    }
}, 1000);

// ----- Details pop-up -----
function renderDetails() {
    const item = current;
    $id('invDPhoto').innerHTML = photoHtml(item);
    $id('invDBadges').innerHTML = badges(item);
    $id('invDName').textContent = item.name;
    $id('invDSku').textContent = item.eqm + ' | ' + item.tierId;
    const facts = [
        ['Model #', esc(item.model), ''],
        ['Retail price', peso(item.price), ''],
        ['Wholesale price', peso(item.wsPrice), item.wsMin ? 'Each from ' + item.wsMin + ' pcs' : ''],
        ['Discount', item.disc ? item.disc + '% off, ' + peso(item.price * (1 - item.disc / 100)) : 'None', ''],
        ['Stock now (live)', item.stock + ' pcs', ''],
        ['Warranty', item.warranty ? warLabel(item.warranty) : 'No warranty', ''],
    ];
    let html = '';
    for (let i = 0; i < facts.length; i++) {
        html = html + '<div class="col"><div class="inv-box h-100"><small>' + facts[i][0] + '</small><b>' + facts[i][1] + '</b>' +
            (facts[i][2] ? '<span class="inv-hint d-block">' + facts[i][2] + '</span>' : '') + '</div></div>';
    }
    $id('invDFacts').innerHTML = html;
}
async function showAuditHistory() {
    $id('invDAudits').innerHTML = '<li>Loading...</li>';
    try {
        const answer = await api.getItemAudits(current.item_id);
        let html = '';
        for (let i = 0; i < answer.data.length; i++) {
            const a = answer.data[i];
            const difference = a.counted - a.expected;
            let result = 'No change';
            if (difference < 0) {
                result = 'Removed ' + (-difference) + ' pcs';
            } else if (difference > 0) {
                result = 'Added ' + difference + ' pcs';
            }
            html = html + '<li><b>' + longDate(a.date) + '</b> by ' + esc(a.by) + '<br>' + result + ' (' + a.expected + ' → ' + a.counted + ')</li>';
        }
        $id('invDAudits').innerHTML = html || '<li>No audits yet.</li>';
    } catch (error) {
        $id('invDAudits').innerHTML = '<li>Could not load the audit history.</li>';
    }
}
// Opens the View details pop-up of one product
function openDetails(itemId) {
    const item = findItem(itemId);
    if (!item) {
        toast('That product is no longer in the inventory.', true);
        return;
    }
    current = item;
    $id('invAuditForm').hidden = true;
    renderDetails();
    if (isAdmin()) {
        showAuditHistory();
    }
    modal('invDetails').show();
}
// Goes to the Inventory page, scrolls to the product and opens its details (used by the bell and "Item added")
async function viewProduct(itemId) {
    const bell = document.querySelector('[data-bs-toggle="dropdown"][aria-expanded="true"]');
    if (bell) {
        bootstrap.Dropdown.getOrCreateInstance(bell).hide();
    }
    $id('invSearch').value = '';   // so the product is not hidden by an old search
    await showView('inventory');
    renderInventory();
    const button = $id('invGrid').querySelector('[data-id="' + itemId + '"]');
    if (button) {
        button.closest('.inv-card').scrollIntoView({ block: 'center' });
    }
    openDetails(itemId);
}
$id('invGrid').addEventListener('click', function (event) {
    const button = event.target.closest('[data-id]');
    if (button) {
        if (button.dataset.editItem === 'true' && isAdmin()) {
            const item = findItem(Number(button.dataset.id));
            if (!item) {
                toast('That product is no longer in the inventory.', true);
                return;
            }
            openItemForm(item);
            return;
        }
        openDetails(Number(button.dataset.id));
    }
});

// New stock ("Start audit"): the quantity typed here is ADDED to the stock the item already has
function showNewTotal() {
    const added = Number($id('invCount').value);
    $id('invAuditTotal').textContent = Number.isInteger(added) && added > 0
        ? current.stock + ' + ' + added + ' = ' + (current.stock + added) + ' pcs' : '';
}
$id('invCount').addEventListener('input', function () {
    showNewTotal();
    $id('invAuditForm').scrollIntoView({ block: 'end' });
});
$id('invAuditBtn').addEventListener('click', function () {
    $id('invAuditForm').hidden = false;
    say($id('invAuditMsg'), '', false);
    $id('invCount').value = '';
    $id('invAuditTotal').textContent = '';
    $id('invCount').focus();
    $id('invAuditForm').scrollIntoView({ block: 'end' });
});
$id('invAuditForm').addEventListener('submit', async function (event) {
    event.preventDefault();
    const added = Number($id('invCount').value);
    if (!Number.isInteger(added) || added < 1) {
        say($id('invAuditMsg'), 'Enter a whole number of 1 or more.', true);
        return;
    }
    const itemId = current.item_id;
    const button = $id('invAuditSave');
    button.disabled = true;   // a double click must not add the stock twice
    say($id('invAuditMsg'), '', false);
    try {
        await loadItems();   // get the latest stock first, in case something was just sold
        const latest = findItem(itemId);
        if (!latest) {
            throw new Error('That product is no longer in the inventory.');
        }
        await api.editItem({ item_id: itemId, counted: latest.stock + added });
        await loadItems();
        current = findItem(itemId);
        $id('invAuditForm').hidden = true;
        renderDetails();
        showAuditHistory();
        toast('Stock updated: ' + current.stock + ' pcs.');
    } catch (error) {
        say($id('invAuditMsg'), error.message, true);
    }
    button.disabled = false;
});

// Delete a product
$id('invDelBtn').addEventListener('click', function () {
    $id('invDelSub').textContent = current.name + ' · ' + current.eqm;
    $id('invDelWarn').textContent = 'Remove this product from the inventory? ' +
        (current.stock ? current.stock + ' pcs still in stock will no longer be counted. ' : '') +
        'Past transactions stay in the records. This can’t be undone.';
    swapModal('invDetails', function () { modal('invDelModal').show(); });
});
$id('invDelConfirm').addEventListener('click', async function () {
    try {
        await api.deleteItem(current.item_id);
        modal('invDelModal').hide();
        toast('Product deleted.');
        current = null;
        await loadItems();
    } catch (error) {
        toast(error.message, true);
    }
});

// ----- Add / Edit form -----
function openItemForm(item) {
    editing = item;
    newPhoto = '';
    photoChanged = false;
    $id('invForm').reset();
    $id('invFormTitle').textContent = item ? 'Edit item' : 'Add item';
    say($id('invFormMsg'), '', false);
    if (item) {
        $id('invName').value = item.name;
        $id('invModel').value = item.model;
        $id('invPrice').value = item.price;
        $id('invDisc').value = item.disc;
        $id('invStock').value = item.stock;
        $id('invWarranty').value = item.warranty || '';   // days
        $id('invWsPrice').value = item.wsPrice || '';
        $id('invWsMin').value = item.wsMin || '';
        $all('[name="invCat"]').forEach(function (box) {
            box.checked = item.cat === 'Both' || item.cat === box.value; // check both boxes if the item is in both categories
        });
    }
    $id('invPreview').innerHTML = (item && item.photo) ? '<img src="' + esc(item.photo) + '" alt="">' : '<i class="bi bi-upload"></i>';
    syncCatHint(); // make sure the category hint matches the checked boxes
    showWarrantyHint();
    modal('invFormModal').show();
}

// Under the Warranty box: shows what the typed days mean ("150" -> "Shows as: 5 months")
function showWarrantyHint() {
    const days = parseInt($id('invWarranty').value, 10);
    $id('invWarrantyHint').textContent = days > 0 ? 'Shows as: ' + warLabel(days) : '';
}
$id('invWarranty').addEventListener('input', showWarrantyHint);

// Product prices are always recorded for both retail and wholesale.
function selectedCats() {
    return Array.prototype.filter.call($all('[name="invCat"]'), function (b) { return b.checked; })
        .map(function (b) { return b.value; });
}
function syncCatHint() {
    const cats = selectedCats();
    $id('invCatHint').textContent = cats.length ? cats.join(' + ') : 'no category';
}

$id('invAddBtn').addEventListener('click', function () { openItemForm(null); });
$id('invEditBtn').addEventListener('click', function () {
    const item = current;
    swapModal('invDetails', function () { openItemForm(item); });
});
$id('invForm').addEventListener('change', function (event) {
    if (event.target.name === 'invCat') {
        // At least one category must stay selected: if the person unticks the
        // last one, tick it again
        if (selectedCats().length === 0) {
            event.target.checked = true;
        }
        syncCatHint();
    }
});
$id('invFile').addEventListener('change', function (event) {
    const file = event.target.files[0];
    if (!file) {
        return;
    }
    readPhoto(file, function (dataUrl) {
        newPhoto = dataUrl;
        photoChanged = true;
        $id('invPreview').innerHTML = '<img src="' + dataUrl + '" alt="">';
        say($id('invFormMsg'), '', false);
    }, function (message) {
        say($id('invFormMsg'), message, true);
        event.target.value = '';
    });
});
$id('invForm').addEventListener('submit', async function (event) {
    event.preventDefault();
    // The form is validated on the server, so we just check that at least one category is selected
    const cats = selectedCats();
    const isRetail = cats.indexOf('Retail') !== -1;
    const isWholesale = cats.indexOf('Wholesale') !== -1;
    // The server checks everything and sends back a message if something is wrong
    const form = {
        name: $id('invName').value, model: $id('invModel').value,
        price: $id('invPrice').value,
        disc: $id('invDisc').value || 0, stock: $id('invStock').value, warranty: $id('invWarranty').value,
        wsPrice: $id('invWsPrice').value, wsMin: $id('invWsMin').value,
        cat: isRetail && isWholesale ? 'Both' : cats[0]
    };
    if (photoChanged) {
        form.photo = newPhoto;
    }
    try {
        if (editing) {
            form.item_id = editing.item_id;
            await api.editItem(form);
            modal('invFormModal').hide();
            toast('Item updated.');
            await loadItems();
            return;
        }
        const oldIds = items.map(function (item) { return item.item_id; });
        await api.addItem(form);
        await loadItems();
        // the new product is the one whose ID was not in the list before
        const fresh = items.filter(function (item) { return oldIds.indexOf(item.item_id) === -1; });
        const added = fresh.find(function (item) { return item.name === form.name.trim(); }) || fresh[0];
        if (!added) {
            modal('invFormModal').hide();
            toast('Item added.');
            return;
        }
        addedId = added.item_id;
        $id('invAddedName').textContent = added.name + ' · ' + added.eqm;
        swapModal('invFormModal', function () { modal('invAddedModal').show(); });
    } catch (error) {
        say($id('invFormMsg'), error.message, true);
    }
});
let addedId = null;   // the product shown in the "Item added" pop-up
$id('invAddedView').addEventListener('click', function () {
    swapModal('invAddedModal', function () { viewProduct(addedId); });
});

/* ============================================================
   5. POS (point of sale)
   ============================================================ */

let cart = [];              // [{ id: item_id, qty: 2 }, ...]
let held = [];              // orders put on hold: [{ no: 1, time: ..., cart: [...] }]
let heldNo = null;          // the held-order number of a recalled order (kept if it is held again)
let posFilter = 'All';
let payMethod = 'Cash';     // 'Cash' or 'GCash'

// Held orders are kept in this browser, so a page refresh does not lose them
function loadHeldOrders() {
    try {
        return JSON.parse(localStorage.getItem('bne_held_orders_' + me.id) || '[]');
    } catch (error) {
        return [];
    }
}
function saveHeldOrders() {
    try {
        localStorage.setItem('bne_held_orders_' + me.id, JSON.stringify(held));
    } catch (error) {
        // storage is full or blocked; the order stays in memory only
    }
}

// Every held order gets its own number (H-001, H-002, ...). The sale's order number is given when it is paid.
function nextHoldNo() {
    let last = 0;
    for (let i = 0; i < held.length; i++) {
        last = Math.max(last, held[i].no || 0);
    }
    try {
        last = Math.max(last, Number(localStorage.getItem('bne_hold_counter_' + me.id)) || 0);
        localStorage.setItem('bne_hold_counter_' + me.id, last + 1);
    } catch (error) {
        // storage is blocked; numbering still works while the page is open
    }
    return last + 1;
}
function holdLabel(no) {
    return 'H-' + String(no).padStart(3, '0');
}

// ----- Prices (the server uses the same rules when the sale is saved) -----
// Wholesale price is used when the quantity reaches the minimum
function unitPrice(item, qty) {
    if (item.wsMin && qty >= item.wsMin) {
        return item.wsPrice;
    }
    return item.price;
}
// Price of a whole line, after the item's discount
function lineNet(item, qty) {
    return Math.round(unitPrice(item, qty) * qty * (100 - item.disc)) / 100;
}
// Subtotal, discount, VAT (prices already include 12% VAT) and total of the cart
function posSum() {
    let subtotal = 0;
    let total = 0;
    for (let i = 0; i < cart.length; i++) {
        const item = findItem(cart[i].id);
        subtotal = subtotal + unitPrice(item, cart[i].qty) * cart[i].qty;
        total = total + lineNet(item, cart[i].qty);
    }
    total = Math.round(total * 100) / 100;
    return { subtotal: subtotal, total: total, discount: subtotal - total, vat: total - total / 1.12 };
}
function totalRows(sum, longNames) {
    return dlRows([
        ['Subtotal', peso(sum.subtotal)],
        [longNames ? 'Discount (items on promo)' : 'Discount', '−' + peso(sum.discount), 'pos-less'],
        [longNames ? 'VAT 12% (included in prices)' : 'VAT 12% (included)', peso(sum.vat)],
        ['Total', peso(sum.total), 'pos-total']
    ]);
}
function inCart(itemId) {
    for (let i = 0; i < cart.length; i++) {
        if (cart[i].id === itemId) {
            return cart[i].qty;
        }
    }
    return 0;
}

// ----- Drawing the product cards and the order -----
function renderPosProducts() {
    const search = $id('posSearch').value.trim().toLowerCase();
    let html = '';
    // A to Z by product name (numbers count as numbers, so 14 comes before 16 and 100 after 20)
    const sorted = items.slice().sort(function (a, b) {
        return a.name.localeCompare(b.name, undefined, { numeric: true, sensitivity: 'base' });
    });
    for (let i = 0; i < sorted.length; i++) {
        const item = sorted[i];
        const words = (item.name + ' ' + item.model + ' ' + item.eqm + ' ' + item.tierId).toLowerCase();
        if (search !== '' && words.indexOf(search) === -1) {
            continue;
        }
        const st = stockStatus(item);
        html = html + '<button type="button" class="pos-card" data-id="' + item.item_id + '"' + (item.stock ? '' : ' disabled') + '>' +
            '<span class="inv-photo">' + photoHtml(item) + (item.disc ? '<span class="inv-off">' + item.disc + '% off</span>' : '') +
            (inCart(item.item_id) ? '<span class="pos-in">' + inCart(item.item_id) + ' in order</span>' : '') + '</span>' +
            '<span class="pos-info">' +
            (st[1] === 'low' ? '<span class="inv-status low">Low stock</span>' : '') +
            '<span class="pos-name">' + esc(item.name) + '</span><span class="pos-meta">Model #: ' + esc(item.model) + '</span>' +
            priceView(item, posFilter, 'pos-price') +
            (item.wsMin ? '<span class="pos-meta">Wholesale ' + peso(item.wsPrice) + ' each from ' + item.wsMin + ' pcs</span>' : '') +
            (item.warranty ? '<span class="pos-meta pos-war"><i class="bi bi-shield-check" aria-hidden="true"></i> ' + warLabel(item.warranty) + ' warranty</span>' : '') +
            '<span class="pos-stock ' + st[1] + '">' + (item.stock ? 'Stock: ' + item.stock + ' pcs' : 'Out of stock') + '</span></span></button>';
    }
    $id('posGrid').innerHTML = html || '<p>No products found.</p>';
}

// ----- Phone / tablet cart (the order form opens from the cart button) -----
var prevCartPieces = 0;   // var on purpose, so it can be used before this line runs

function cartPieces() {
    let n = 0;
    for (let i = 0; i < cart.length; i++) {
        n += cart[i].qty;
    }
    return n;
}

function openCart() {
    $id('viewPos').classList.add('cart-open');
    $id('posCartBtn').setAttribute('aria-expanded', 'true');
}

function closeCart() {
    $id('viewPos').classList.remove('cart-open');
    $id('posCartBtn').setAttribute('aria-expanded', 'false');
}

// Updates the number on the cart button. Closes the cart when the order becomes empty
// (sale finished, held or voided).
function updateCartFab() {
    const pieces = cartPieces();
    const badge = $id('posFabCount');
    const fab = $id('posCartBtn');
    badge.textContent = pieces;
    badge.hidden = (pieces === 0);
    fab.setAttribute('aria-label', 'Open cart, ' + pieces + (pieces === 1 ? ' piece' : ' pieces'));
    if (pieces > prevCartPieces) {
        fab.classList.remove('bump');
        void fab.offsetWidth;          // restart the little pop animation
        fab.classList.add('bump');
    }
    if (pieces === 0 && prevCartPieces > 0) {
        closeCart();
    }
    prevCartPieces = pieces;
}

$id('posCartBtn').addEventListener('click', openCart);
$id('posCartClose').addEventListener('click', closeCart);
$id('posScrim').addEventListener('click', closeCart);
document.addEventListener('keydown', function (event) {
    if (event.key === 'Escape' && $id('viewPos').classList.contains('cart-open')
        && !document.querySelector('.modal.show')) {
        closeCart();
    }
});

function renderCart() {
    // remove lines whose item is gone, and never keep more than the stock
    const kept = [];
    for (let i = 0; i < cart.length; i++) {
        const item = findItem(cart[i].id);
        if (item && item.stock > 0) {
            cart[i].qty = Math.min(cart[i].qty, item.stock);
            kept.push(cart[i]);
        }
    }
    cart = kept;
    if (cart.length === 0) {
        heldNo = null;   // paid, voided or emptied: the next order starts fresh
    }

    $id('posOrderNo').textContent = '#' + nextOrderNo;
    $id('posCount').textContent = cart.length + (cart.length === 1 ? ' item' : ' items');
    $id('posRecall').textContent = held.length ? 'Recall (' + held.length + ')' : 'Recall';
    updateCartFab();

    let html = '';
    for (let i = 0; i < cart.length; i++) {
        const item = findItem(cart[i].id);
        const qty = cart[i].qty;
        const st = stockStatus(item);
        let wholesaleNote = '';
        if (item.wsMin) {
            wholesaleNote = qty >= item.wsMin ? 'Wholesale price applied: ' + peso(item.wsPrice) + ' each'
                : 'Wholesale ' + peso(item.wsPrice) + ' each from ' + item.wsMin;
        }
        html = html + '<li data-id="' + item.item_id + '"><div class="pos-line-name"><b>' + esc(item.name) + '</b>' +
            '<small>Model #: ' + esc(item.model) + ' · ' + item.eqm + (item.disc ? ' · ' + item.disc + '% off' : '') + '</small>' +
            (item.warranty ? '<small class="pos-war"><i class="bi bi-shield-check" aria-hidden="true"></i> ' + warLabel(item.warranty) + ' warranty</small>' : '') +
            (wholesaleNote ? '<small>' + wholesaleNote + '</small>' : '') +
            (st[1] === 'low' ? '<span class="inv-status low">Low stock: ' + item.stock + ' left</span>' : '') + '</div>' +
            // able to type qty with plus and minus buttons
            '<div class="pos-qty"><button type="button" data-act="minus" aria-label="Less">−</button>' +
            '<input type="number" class="pos-qty-input" value="' + qty + '" min="1" max="' + item.stock + '" inputmode="numeric" aria-label="Quantity for ' + esc(item.name) + '">' +
            '<button type="button" data-act="plus" aria-label="More">+</button></div>' +
            '<div class="pos-line-end"><b>' + peso(lineNet(item, qty)) + '</b><button type="button" data-act="remove" data-shortcut="void-item">Remove</button></div></li>';
    }
    $id('posLines').innerHTML = html || '<li class="pos-empty">Tap a product to add it.</li>';
    $id('posTotals').innerHTML = totalRows(posSum(), true);
    renderPayment();
    renderPosProducts();
}

// Change due (cash) and the GCash hint
function renderPayment() {
    const total = posSum().total;
    const change = Number($id('posReceived').value) - total;
    $id('posChange').textContent = peso(Math.max(change, 0));
    $id('posQrAmount').textContent = peso(total);
    const hasReference = $id('posWalletRef').value.trim() !== '';
    $id('posWalletNote').textContent = hasReference ? 'Payment received, no change due'
        : 'Check that ' + peso(total) + ' arrived before you finalize. No change due.';
    $id('posWalletNote').classList.toggle('paid', hasReference);
}
function resetPayment() {
    $id('posReceived').value = '';
    $id('posWalletRef').value = '';
    say($id('posMsg'), '', false);
}
function addToCart(item) {
    if (!item || item.stock === 0) {
        return;
    }
    let line = null;
    for (let i = 0; i < cart.length; i++) {
        if (cart[i].id === item.item_id) {
            line = cart[i];
        }
    }
    if (line && line.qty >= item.stock) {
        say($id('posMsg'), 'Only ' + item.stock + ' pcs in stock.', true);
        return;
    }
    if (line) {
        line.qty++;
    } else {
        cart.push({ id: item.item_id, qty: 1 });
    }
    say($id('posMsg'), '', false);
    renderCart();
}

// Called every time the POS page is opened
function openPos() {
    const now = new Date().toLocaleString('en-US', { weekday: 'short', month: 'long', day: 'numeric', year: 'numeric', hour: 'numeric', minute: '2-digit' });
    $id('posCashier').textContent = 'Cashier: ' + me.name + ' (' + me.role + '), ' + now;
    closeCart();
    prevCartPieces = cartPieces();
    renderCart();
}

// ----- Clicks on the POS page -----
$id('posGrid').addEventListener('click', function (event) {
    const card = event.target.closest('[data-id]');
    if (card) {
        addToCart(findItem(Number(card.dataset.id)));
    }
});
$id('posSearch').addEventListener('input', renderPosProducts);
// Scanner: typing an equipment ID or tier ID and pressing Enter adds that product
$id('posSearch').addEventListener('keydown', function (event) {
    if (event.key !== 'Enter') {
        return;
    }
    const typed = event.target.value.trim().toLowerCase();
    for (let i = 0; i < items.length; i++) {
        if (items[i].eqm.toLowerCase() === typed || items[i].tierId.toLowerCase() === typed) {
            addToCart(items[i]);
            event.target.value = '';
            renderPosProducts();
            return;
        }
    }
});
$id('posPills').addEventListener('click', function (event) {
    const pill = event.target.closest('button');
    if (!pill) {
        return;
    }
    posFilter = pill.dataset.price;
    $all('button', $id('posPills')).forEach(function (b) { b.setAttribute('aria-pressed', b === pill); });
    renderPosProducts();
});

// The + / − / Remove buttons of an order line
$id('posLines').addEventListener('click', function (event) {
    const button = event.target.closest('[data-act]');
    if (!button) {
        return;
    }
    const itemId = Number(button.closest('li').dataset.id);
    let line = null;
    for (let i = 0; i < cart.length; i++) {
        if (cart[i].id === itemId) {
            line = cart[i];
        }
    }
    if (button.dataset.act === 'plus') {
        addToCart(findItem(itemId));
        return;
    }
    line.qty = (button.dataset.act === 'remove') ? 0 : line.qty - 1;
    cart = cart.filter(function (l) { return l.qty > 0; });
    say($id('posMsg'), '', false);
    renderCart();
});

// Typing a quantity in the box of an order line
$id('posLines').addEventListener('change', function (event) {
    const input = event.target.closest('.pos-qty-input');
    if (!input) {
        return;
    }
    const itemId = Number(input.closest('li').dataset.id);
    const item = findItem(itemId);
    if (!item) {
        return;
    }
    let line = null;
    for (let i = 0; i < cart.length; i++) {
        if (cart[i].id === itemId) {
            line = cart[i];
        }
    }
    if (!line) {
        return;
    }
    let typed = parseInt(input.value, 10);
    if (isNaN(typed) || typed < 1) {
        typed = 1;
    }
    if (typed > item.stock) {
        typed = item.stock;
        say($id('posMsg'), 'Only ' + item.stock + ' pcs in stock.', true);
    } else {
        say($id('posMsg'), '', false);
    }
    line.qty = typed;
    renderCart();
});

$id('posLines').addEventListener('keydown', function (event) {
    if (event.key === 'Enter' && event.target.classList.contains('pos-qty-input')) {
        event.preventDefault();
        event.target.blur(); // triggers the 'change' event above to update totals
    }
});
$id('posMethods').addEventListener('click', function (event) {
    const button = event.target.closest('button');
    if (!button) {
        return;
    }
    payMethod = button.dataset.method;
    $all('button', $id('posMethods')).forEach(function (b) { b.setAttribute('aria-pressed', b === button); });
    $id('payCash').hidden = payMethod !== 'Cash';
    $id('payWallet').hidden = payMethod !== 'GCash';
    say($id('posMsg'), '', false);
});
$id('posReceived').addEventListener('input', renderPayment);
$id('posWalletRef').addEventListener('input', function (event) {
    // digits only, up to 13 (this also cleans pasted text such as "1234 567 890123")
    event.target.value = event.target.value.replace(/\D/g, '').slice(0, 13);
    renderPayment();
});

// Checks the payment. Returns { error } or { received, change } or { ref }.
function paymentInfo(total) {
    if (payMethod === 'Cash') {
        const received = Number($id('posReceived').value);
        if (received < total) {
            return { error: 'Amount received is less than the total.' };
        }
        return { received: received, change: received - total };
    }
    const reference = $id('posWalletRef').value.trim();
    if (reference === '') {
        return { error: 'Enter the GCash reference number.' };
    }
    if (!/^\d{1,13}$/.test(reference)) {
        return { error: 'The GCash reference number must be digits only, up to 13.' };
    }
    return { ref: reference };
}

// ----- Finalize -> Confirm -> Payment successful -----
$id('posFinalize').addEventListener('click', function () {
    if (cart.length === 0) {
        say($id('posMsg'), 'Add at least one product.', true);
        return;
    }
    const sum = posSum();
    const pay = paymentInfo(sum.total);
    if (pay.error) {
        say($id('posMsg'), pay.error, true);
        return;
    }
    say($id('posMsg'), '', false);
    $id('posConfirmSub').textContent = 'Order #' + nextOrderNo + ', Cashier ' + me.name;
    let lines = '';
    for (let i = 0; i < cart.length; i++) {
        const item = findItem(cart[i].id);
        lines = lines + '<li><span>' + esc(item.name) + ' <small>× ' + cart[i].qty + (item.disc ? ', ' + item.disc + '% off' : '') + '</small>' +
            '<small class="d-block">Model #: ' + esc(item.model) + '</small></span><b>' + peso(lineNet(item, cart[i].qty)) + '</b></li>';
    }
    $id('posConfirmLines').innerHTML = lines;
    $id('posConfirmTotals').innerHTML = totalRows(sum, false);
    $id('posConfirmPay').innerHTML = payRows(payMethod, pay.received, pay.change, pay.ref, sum.total, 'Payment method', 'Amount received');
    modal('posConfirm').show();
});

// The payment lines shown on the confirm window, the success window and the receipt
function payRows(method, received, change, reference, total, methodLabel, receivedLabel) {
    if (method === 'Cash') {
        return dlRows([[methodLabel, 'Cash'], [receivedLabel, peso(received)], ['Change', peso(change)]]);
    }
    return dlRows([[methodLabel, 'GCash'], ['Reference no.', esc(reference)], ['Amount paid', peso(total)]]);
}

$id('posConfirmBtn').addEventListener('click', async function () {
    const button = $id('posConfirmBtn');
    const sum = posSum();
    const pay = paymentInfo(sum.total);
    if (cart.length === 0 || pay.error) {
        return;
    }
    // We only send WHICH items and HOW MANY. The server works out the prices.
    const order = [];
    for (let i = 0; i < cart.length; i++) {
        order.push({ item_id: cart[i].id, quantity: cart[i].qty });
    }
    button.disabled = true;
    try {
        const answer = await api.checkout(order, payMethod, pay.received, pay.ref);
        const receipt = receiptFromServer(answer.receipt);
        cart = [];
        resetPayment();
        fillReceipt(receipt);
        fillSuccess(receipt);
        swapModal('posConfirm', function () { modal('posSuccess').show(); });
        loadItems().then(loadTransactions).then(loadReport).catch(function () { });
    } catch (error) {
        modal('posConfirm').hide();
        say($id('posMsg'), error.message, true);
        loadItems().catch(function () { });
    }
    button.disabled = false;
});

// ----- Hold / Recall / Void -----
$id('posHold').addEventListener('click', function () {
    if (cart.length === 0) {
        say($id('posMsg'), 'Nothing to hold.', true);
        return;
    }
    const holdNo = heldNo || nextHoldNo();
    held.push({ no: holdNo, time: new Date().toISOString(), cart: cart });
    saveHeldOrders();
    cart = [];
    resetPayment();
    renderCart();
    toast('Order ' + holdLabel(holdNo) + ' is on hold. Use Recall to bring it back.');
});
$id('posRecall').addEventListener('click', function () {
    if (held.length === 0) {
        say($id('posMsg'), 'No held orders.', true);
        return;
    }
    if (cart.length > 0) {
        say($id('posMsg'), 'Hold or void the current order first.', true);
        return;
    }
    let html = '';
    for (let i = 0; i < held.length; i++) {
        const names = [];
        for (let j = 0; j < held[i].cart.length; j++) {
            const item = findItem(held[i].cart[j].id);
            if (item) {
                names.push(held[i].cart[j].qty + ' × ' + esc(item.name));
            }
        }
        html = html + '<li><span><b class="pos-held-no">Order ' + holdLabel(held[i].no) + '</b>' +
            '<small class="d-block">Held at ' + clockTime(held[i].time) + '</small><small class="d-block">' + names.join(', ') +
            '</small></span><button type="button" class="btn inv-btn-line" data-held="' + i + '">Recall</button></li>';
    }
    $id('posHeldList').innerHTML = html;
    modal('posHeld').show();
});
$id('posHeldList').addEventListener('click', function (event) {
    const button = event.target.closest('[data-held]');
    if (!button) {
        return;
    }
    const order = held.splice(Number(button.dataset.held), 1)[0];
    saveHeldOrders();
    cart = order.cart;
    heldNo = order.no;
    resetPayment();
    renderCart();
    modal('posHeld').hide();
    toast('Order ' + holdLabel(order.no) + ' was recalled.');
});
$id('posVoid').addEventListener('click', function () {
    if (cart.length === 0) {
        say($id('posMsg'), 'Nothing to void.', true);
        return;
    }
    modal('posVoidModal').show();
});
$id('posVoidConfirm').addEventListener('click', async function () {
    try {
        await api.voidOrder(nextOrderNo, cart.length, posSum().total);   // saved in the Audit log
        toast('Order voided.');
    } catch (error) {
        toast(error.message, true);
    }
    cart = [];
    resetPayment();
    renderCart();
    modal('posVoidModal').hide();
});

// ----- Receipt and "Payment successful" pop-ups -----
// A receipt is one plain object, whether it comes from a new sale or from the Transaction list:
// { order_no, token, date, cashier, method, ref, received, change, subtotal, discount, vat, total, lines: [...] }
function receiptFromServer(r) {
    return {
        order_no: r.order_no, token: r.receipt_token, date: fullDateTime(r.created_at), cashier: r.cashier,
        method: r.payment_method, ref: r.payment_ref, received: r.amount_received, change: r.change_amount,
        subtotal: r.subtotal, discount: r.discount_amount, vat: r.vat_amount, total: r.total_amount, lines: r.lines
    };
}
function receiptFromTransactions(orderNo, rows) { // rows = transactions from the server
    const lines = [];
    let first = null;
    let subtotal = 0;
    let total = 0;
    for (let i = rows.length - 1; i >= 0; i--) { // reverse order so the first line is the first item sold
        const t = rows[i]; // t = { order_no, token, when, staff, method, ref, received, change, name, model, qty, unit_price, disc, total, warranty, warranty_end }
        if (t.order_no !== orderNo) {
            continue;
        }
        if (first === null) {
            first = t;
        }
        subtotal = subtotal + t.unit_price * t.qty;
        total = total + t.total;
        lines.push({
            name: t.name, model: t.model, qty: t.qty, unit_price: t.unit_price, discount: t.disc,
            line_total: t.total, warranty_days: t.warranty, warranty_end: t.warranty_end
        });
    }
    return {
        order_no: orderNo, token: first.token, date: fullDateTime(first.when), cashier: first.staff, method: first.method,
        ref: first.ref, received: first.received, change: first.change, subtotal: subtotal, discount: subtotal - total,
        vat: total - total / 1.12, total: total, lines: lines
    };
}
function warrantyText(line) {
    if (!line.warranty_days) {
        return 'No warranty';
    }
    return warLabel(line.warranty_days) + ', valid until ' + longDate(line.warranty_end);
}
function receiptUrl(receipt) {
    return location.origin + location.pathname + '?token=' + receipt.token;
}

function fillReceipt(r) {
    $id('rcStoreName').textContent = STORE.name;
    $id('rcStoreAddr').textContent = STORE.address;
    $id('rcStoreContact').textContent = STORE.contact;
    $id('rcInfo').innerHTML = dlRows([['Order', '#' + r.order_no], ['Date', r.date], ['Cashier', esc(r.cashier)]]);
    let lines = '';
    let warranty = '';
    for (let i = 0; i < r.lines.length; i++) {
        const l = r.lines[i];
        lines = lines + '<li><span>' + esc(l.name) + '<small class="d-block">Model #: ' + esc(l.model) + '</small><small class="d-block">' +
            l.qty + ' × ' + peso(l.unit_price) + (l.discount ? ', ' + l.discount + '% off' : '') + '</small></span><b>' + peso(l.line_total) + '</b></li>';
        warranty = warranty + '<p><b>' + esc(l.name) + '</b><br>' + warrantyText(l) + '</p>';
    }
    $id('rcLines').innerHTML = lines;
    $id('rcTotals').innerHTML = totalRows(r, false);
    $id('rcPay').innerHTML = payRows(r.method, r.received, r.change, r.ref, r.total, 'Payment', 'Cash');
    $id('rcWarranty').innerHTML = warranty;
    $id('rcQr').innerHTML = qrSvg(receiptUrl(r));
}
function fillSuccess(r) {
    $id('okSub').textContent = 'Order #' + r.order_no + ' · Cashier ' + r.cashier;
    let lines = '';
    for (let i = 0; i < r.lines.length; i++) {
        lines = lines + '<li><span>' + esc(r.lines[i].name) + ' <small>× ' + r.lines[i].qty + '</small></span><b>' + peso(r.lines[i].line_total) + '</b></li>';
    }
    $id('okLines').innerHTML = lines;
    $id('okTotals').innerHTML = totalRows(r, false);
    $id('okPay').innerHTML = payRows(r.method, r.received, r.change, r.ref, r.total, 'Payment method', 'Amount received');
    $id('okQr').innerHTML = $id('rcQr').innerHTML;
    $id('okQrHint').textContent = 'Tap the QR code to enlarge it, then ask the customer to scan it with their phone camera. ' +
        'They can view and download the receipt there.';
}

// Tap a QR code to enlarge it
function zoomQr(box) {
    if (box.innerHTML === '') {
        return;
    }
    $id('qrZoomImg').innerHTML = box.innerHTML;
    $id('qrZoom').hidden = false;
}
$id('rcQr').addEventListener('click', function () { zoomQr($id('rcQr')); });
$id('okQr').addEventListener('click', function () { zoomQr($id('okQr')); });
$id('qrZoomClose').addEventListener('click', function () { $id('qrZoom').hidden = true; });
$id('qrZoom').addEventListener('click', function (event) {
    if (event.target === $id('qrZoom')) {
        $id('qrZoom').hidden = true;
    }
});
document.addEventListener('keydown', function (event) {
    if (event.key === 'Escape') {
        $id('qrZoom').hidden = true;
    }
    if ((event.key === 'Enter' || event.key === ' ') && (event.target === $id('rcQr') || event.target === $id('okQr'))) {
        event.preventDefault();
        zoomQr(event.target);
    }
});

/* ============================================================
   6. TRANSACTIONS (one row for every item sold)
   ============================================================ */

let txFilter = 'All';
let txCurrent = null;       // the transaction open in the details pop-up
let txResult = '';          // staff check result: 'fail', 'pass' or '' (nothing picked yet)
const DAY = 86400000;       // one day in milliseconds

function shortDate(value) {   // Dec 11, 2026
    return toDate(value).toLocaleDateString('en-US', { timeZone: TIME_ZONE, month: 'short', day: 'numeric', year: 'numeric' });
}
function isReturned(t) {
    return t.decision === 'Approved';
}
function isRefused(t) {
    return t.decision === 'Refused';
}

// How much warranty is left? (The server gives the date the warranty ends.)
function countdown(t) {
    const end = toDate(t.warranty_end);
    const bought = toDate(t.when);
    const now = new Date();
    if (now >= end) {
        return { expired: true, end: end, left: '', soon: false, percent: 0 };
    }
    // count the months and days from now until the end
    let months = (end.getFullYear() - now.getFullYear()) * 12 + end.getMonth() - now.getMonth();
    let middle = new Date(now);
    middle.setMonth(middle.getMonth() + months);
    if (middle > end) {
        months--;
        middle = new Date(now);
        middle.setMonth(middle.getMonth() + months);
    }
    const days = Math.floor((end - middle) / DAY);
    const parts = [];
    if (months > 0) {
        parts.push(months + (months === 1 ? ' month' : ' months'));
    }
    if (days > 0) {
        parts.push(days + (days === 1 ? ' day' : ' days'));
    }
    return {
        expired: false, end: end, left: parts.join(', ') || 'Less than a day',
        soon: (end - now) <= 30 * DAY,
        percent: Math.max(0, Math.min(100, Math.round((end - now) / (end - bought) * 100)))
    };
}

// A return is only accepted while the item is under warranty and nobody decided yet
function returnCheck(t) {
    if (isReturned(t)) {
        return { ok: false, why: 'Already returned' };
    }
    if (isRefused(t)) {
        return { ok: false, why: 'The return was refused after the staff check' };
    }
    if (!t.warranty) {
        return { ok: false, why: 'This item has no warranty' };
    }
    if (countdown(t).expired) {
        return { ok: false, why: 'The warranty has expired' };
    }
    return { ok: true, why: '' };
}

// All the words on a row, so the search box can find them (name, model, IDs, cashier, date, price, receipt...)
function rowWords(t) {
    return [
        t.name, t.model, t.eqm, t.tierId, t.cat, t.role, t.staff, 'receipt #' + t.order_no, t.order_no,
        shortDate(t.when), clockTime(t.when), longDate(t.when), t.qty + ' pcs',
        peso(t.total), t.total.toFixed(2), peso(t.unit_price), t.method, t.ref || '',
        isReturned(t) ? 'returned ' + t.decision_reason : 'completed', isRefused(t) ? 'return refused' : ''
    ].join(' ').toLowerCase();
}

function renderTransactions() {
    let html = '';
    for (let i = 0; i < transactions.length; i++) {
        const t = transactions[i];
        const check = returnCheck(t);
        html = html + '<tr data-id="' + t.id + '"><td class="tx-eq">' + esc(t.name) + '<small class="tx-mute">Model #: ' + esc(t.model) +
            '</small><small class="tx-mute">Receipt #' + t.order_no + '</small></td>' +
            '<td>' + shortDate(t.when) + '<small class="tx-mute">' + clockTime(t.when) + '</small></td>' +
            '<td data-access="admin"><div class="emp-who"><span class="emp-av tx-av">' + esc(initials(t.staff)) + '</span><div><strong>' + esc(t.staff) +
            '</strong><span class="tx-role ' + t.role.toLowerCase() + '">' + t.role + '</span></div></div></td>' +
            '<td>' + priceView({ price: t.retail_price, wsPrice: t.wholesale_price }, txFilter, 'tx-price') + '</td>' +
            '<td class="tx-r tx-total">' + peso(t.total) + '</td>' +
            '<td><div class="emp-actions"><button type="button" class="btn inv-btn-line" data-act="view">View details</button>' +
            '<button type="button" class="btn inv-btn-line" data-act="return"' + (check.ok ? '' : ' disabled title="' + check.why + '"') + '>Return</button></div></td></tr>';
    }
    $id('txRows').innerHTML = html || '<tr><td colspan="6" class="emp-empty">No transactions found.</td></tr>';

    const first = transactions.length ? (txPage - 1) * txInfo.per_page + 1 : 0;
    const last = transactions.length ? first + transactions.length - 1 : 0;
    const range = 'Showing ' + first.toLocaleString() + '–' + last.toLocaleString() + ' of ' + txInfo.total.toLocaleString();
    let foot = isAdmin() ? range + ' transactions · Total sales ' + peso(txInfo.sales)
        : range + ' of your transactions · Your total sales ' + peso(txInfo.sales);
    if (txInfo.returned > 0) {
        foot = foot + ' (' + txInfo.returned + ' returned, not counted)';
    }
    $id('txFoot').textContent = foot;

    $id('txPageLabel').textContent = 'Page ' + txPage.toLocaleString() + ' of ' + txInfo.pages.toLocaleString();
    $id('txFirst').disabled = $id('txPrev').disabled = (txPage <= 1);
    $id('txNext').disabled = $id('txLast').disabled = (txPage >= txInfo.pages);
}
$id('txSearch').addEventListener('input', function () {
    clearTimeout(txTimer);
    txTimer = setTimeout(function () {
        txPage = 1;
        loadTransactions().catch(function (error) { toast(error.message, true); });
    }, 500);
});
$id('txFirst').addEventListener('click', function () { goToPage(1); });
$id('txPrev').addEventListener('click', function () { goToPage(txPage - 1); });
$id('txNext').addEventListener('click', function () { goToPage(txPage + 1); });
$id('txLast').addEventListener('click', function () { goToPage(txInfo.pages); });
$id('txJump').addEventListener('change', function () {
    goToPage(Number($id('txJump').value));
    $id('txJump').value = '';
});
$id('txPills').addEventListener('click', function (event) {
    const pill = event.target.closest('button');
    if (!pill) {
        return;
    }
    txFilter = pill.dataset.price;
    $all('button', $id('txPills')).forEach(function (b) { b.setAttribute('aria-pressed', b === pill); });
    renderTransactions();
});

// ----- Details pop-up -----
function findTransaction(id) {
    for (let i = 0; i < transactions.length; i++) {
        if (transactions[i].id === id) {
            return transactions[i];
        }
    }
    return null;
}
function fillTxDetails() {
    const t = txCurrent;
    $id('txdName').textContent = t.name;
    let status = '<span class="tx-status done">Completed</span>';
    if (isReturned(t)) {
        status = '<span class="tx-status returned">Returned</span>';
    } else if (isRefused(t)) {
        status = '<span class="tx-status done">Return refused</span>';
    }
    $id('txdSub').innerHTML = '<span class="tx-tag ' + t.cat.toLowerCase() + '">' + t.cat + '</span> ' + status;

    const payment = t.method === 'Cash' ? 'Cash' : 'GCash, ref ' + esc(t.ref);
    const facts = [
        ['Model #', esc(t.model)],
        ['Items', t.qty + ' pcs'],
        ['Unit price', peso(t.unit_price) + (t.disc ? ', ' + t.disc + '% off' : '')],
        ['Total', peso(t.total)],
        ['Payment', payment],
        ['Date and time', shortDate(t.when) + ', ' + clockTime(t.when)],
        ['Cashier / Admin', esc(t.staff) + ' (' + t.role + ')']
    ];
    let html = '';
    for (let i = 0; i < facts.length; i++) {
        html = html + '<div class="col"><div class="inv-box h-100"><small>' + facts[i][0] + '</small><b>' + facts[i][1] + '</b></div></div>';
    }
    $id('txdFacts').innerHTML = html;
    $id('txdReceiptLabel').textContent = 'View receipt #' + t.order_no;

    // warranty countdown
    if (!t.warranty) {
        $id('txdWarranty').innerHTML = '<p class="mb-0">No warranty on this item.</p>';
    } else if (isReturned(t)) {
        $id('txdWarranty').innerHTML = '<p class="mb-0">' + warLabel(t.warranty) + ' warranty, ended when the item was returned.</p>';
    } else {
        const w = countdown(t);
        const style = w.expired ? 'exp' : (w.soon ? 'soon' : 'ok');
        $id('txdWarranty').innerHTML = '<span class="tx-war ' + style + '">' + (w.expired ? 'Expired' : w.left + ' left') + '</span>' +
            '<div class="progress tx-progress my-2" role="progressbar" aria-label="Warranty time left" aria-valuenow="' + w.percent +
            '" aria-valuemin="0" aria-valuemax="100"><div class="progress-bar" style="width:' + w.percent + '%"></div></div>' +
            '<small class="tx-mute">' + warLabel(t.warranty) + ' warranty · bought ' + shortDate(t.when) + ' · ' +
            (w.expired ? 'ended ' : 'ends ') + shortDate(w.end) + '</small>';
    }

    // return section
    const check = returnCheck(t);
    $id('txCheck').hidden = true;
    $id('txReturnBtn').hidden = false;
    $id('txReturnBtn').disabled = !check.ok;
    $id('txReturnBtn').textContent = isReturned(t) ? 'Item returned' : (isRefused(t) ? 'Return refused' : 'Return item');
    const when = decisionWhen(t);
    if (isReturned(t)) {
        $id('txdReturnInfo').innerHTML = '<p class="mb-0"><b>Returned on ' + when + '</b><br>Cashier / Admin: ' + esc(t.decision_by) + ' (' + t.decision_role +
            ')<br>Staff check: item passed<br>Reason: ' + esc(t.decision_reason) + '<br>Restock: ' + (t.restocked ? 'Yes, ' + t.qty + ' pcs back in stock' : 'No') + '</p>';
    } else if (isRefused(t)) {
        $id('txdReturnInfo').innerHTML = '<p class="mb-0"><b>Return refused on ' + when + '</b><br>Cashier / Admin: ' + esc(t.decision_by) + ' (' + t.decision_role +
            ')<br>Staff check: item failed<br>Reason: ' + esc(t.decision_reason) + '<br>The item was given back to the customer.</p>';
    } else if (check.ok) {
        $id('txdReturnInfo').innerHTML = '<p class="inv-hint mb-0">Returns are accepted while the item is under warranty, after staff checks the item.</p>';
    } else {
        $id('txdReturnInfo').innerHTML = '<p class="inv-hint mb-0">Can’t be returned: ' + check.why.toLowerCase() + '. Returns are only accepted under warranty.</p>';
    }
}
function decisionWhen(t) {
    return t.decision_when ? shortDate(t.decision_when) + ', ' + clockTime(t.decision_when) : '';
}

function openTxDetails(t, askReturn) {
    txCurrent = t;
    fillTxDetails();
    if (askReturn && returnCheck(t).ok) {
        openReturnCheck();
    }
    modal('txDetails').show();
}
$id('txRows').addEventListener('click', function (event) {
    const button = event.target.closest('[data-act]');
    if (!button) {
        return;
    }
    const t = findTransaction(Number(button.closest('tr').dataset.id));
    openTxDetails(t, button.dataset.act === 'return');
});

// View the receipt of this sale. When it is closed, come back to the details.
$id('txdReceiptBtn').addEventListener('click', async function () {
    const orderNo = txCurrent.order_no;
    let rows;
    try {
        rows = (await api.getOrderLines(orderNo)).data;
    } catch (error) {
        toast(error.message, true);
        return;
    }
    swapModal('txDetails', function () {
        fillReceipt(receiptFromTransactions(orderNo, rows));
        $id('posReceipt').addEventListener('hidden.bs.modal', function () { modal('txDetails').show(); }, { once: true });
        modal('posReceipt').show();
    });
});

// ----- Step 1: staff checks the item (Fails / Passes, then Confirm) -----
function setTxResult(result) {
    txResult = result;
    $id('txCheckFail').setAttribute('aria-pressed', result === 'fail');
    $id('txCheckPass').setAttribute('aria-pressed', result === 'pass');
    $id('txCheckConfirm').disabled = (result === '');
}
function openReturnCheck() {
    setTxResult('');
    $id('txReturnBtn').hidden = true;
    $id('txCheck').hidden = false;
}
$id('txReturnBtn').addEventListener('click', openReturnCheck);
$id('txCheckFail').addEventListener('click', function () { setTxResult('fail'); });
$id('txCheckPass').addEventListener('click', function () { setTxResult('pass'); });
$id('txCheckCancel').addEventListener('click', fillTxDetails);
$id('txCheckConfirm').addEventListener('click', function () {
    if (txResult === '') {
        return;
    }
    if (!returnCheck(txCurrent).ok) {   // the warranty may have run out meanwhile
        fillTxDetails();
        return;
    }
    openDecision();
});

// ----- Step 2: a pop-up asks for the reason, then Confirm saves the decision -----
const RETURN_REASONS = {
    fail: ['Not the item on this receipt', 'Damaged by the customer', 'Missing parts or accessories', 'Signs of tampering or repair', 'Other'],
    pass: ['Defective or not working', 'Damaged on delivery', 'Wrong item given', 'Does not match what was ordered', 'Other']
};
function openDecision() {
    const t = txCurrent;
    const refused = (txResult === 'fail');
    $id('txDecTitle').textContent = refused ? 'Return refused' : 'Return approved';
    $id('txDecSub').textContent = t.name + ' · Receipt #' + t.order_no + ' · ' + t.qty + ' pcs';
    $id('txDecBadge').className = 'tx-dec-badge ' + (refused ? 'fail' : 'pass');
    $id('txDecBadge').innerHTML = refused
        ? '<i class="bi bi-x-circle-fill" aria-hidden="true"></i> The item failed the staff check, so it can’t be returned.'
        : '<i class="bi bi-check-circle-fill" aria-hidden="true"></i> The item passed the staff check, so it can be returned.';
    $id('txDecReasonLabel').textContent = refused ? 'Why can’t it be returned?' : 'Why can it be returned?';
    let options = '<option value="">Choose a reason</option>';
    const reasons = RETURN_REASONS[txResult];
    for (let i = 0; i < reasons.length; i++) {
        options = options + '<option>' + reasons[i] + '</option>';
    }
    $id('txDecReason').innerHTML = options;
    $id('txDecNote').value = '';
    say($id('txDecMsg'), '', false);
    $id('txDecRestock').hidden = refused;   // restocking only applies to an approved return
    $all('[name="txRestock"]', $id('txDecision')).forEach(function (r) { r.checked = false; });
    $id('txDecConfirm').textContent = refused ? 'Confirm refusal' : 'Confirm return';
    swapModal('txDetails', function () { modal('txDecision').show(); });
}
$id('txDecCancel').addEventListener('click', function () {
    fillTxDetails();
    swapModal('txDecision', function () { modal('txDetails').show(); });
});
$id('txDecConfirm').addEventListener('click', async function () {
    const refused = (txResult === 'fail');
    const message = $id('txDecMsg');
    const choice = $id('txDecReason').value;
    const note = $id('txDecNote').value.trim().replace(/\s+/g, ' ');
    if (choice === '') {
        say(message, refused ? 'Choose why the item can’t be returned.' : 'Choose why the item can be returned.', true);
        return;
    }
    if (choice === 'Other' && note.length < 5) {
        say(message, 'Describe the reason (at least 5 characters).', true);
        return;
    }
    let reason = choice;
    if (choice === 'Other') {
        reason = note;
    } else if (note !== '') {
        reason = choice + '. ' + note;
    }
    const restockChoice = document.querySelector('#txDecision [name="txRestock"]:checked');
    if (!refused && !restockChoice) {
        say(message, 'Choose whether to restock the item.', true);
        return;
    }
    try {
        await api.decideReturn(txCurrent.id, txResult, reason, restockChoice ? restockChoice.value === 'yes' : false);
        toast(refused ? 'Return refused. The decision was saved.' : 'Return approved. The decision was saved.');
        const id = txCurrent.id;
        await loadTransactions();
        await loadItems();
        await loadReport();
        txCurrent = findTransaction(id);
        // the transaction may have been removed from the list if it was restocked and the filter is not "All"
        if (!txCurrent) {
            swapModal('txDecision', function () { });
            return;
        }
        fillTxDetails();
        swapModal('txDecision', function () { modal('txDetails').show(); });
    } catch (error) {
        say(message, error.message, true);
    }
});

/* ============================================================
   7. EMPLOYEES (admin only)
   ============================================================ */

const ADMIN_LIMIT = 2;      // the store can have 2 admins at most
let empTarget = null;       // the employee a pop-up is about
let empPhoto = '';
let empPhotoChanged = false;
let empEditing = null;      // the employee being edited (null = adding a new one)

async function loadEmployees() {
    const answer = await api.getEmployees();
    employees = answer.data;
    renderEmployees();
    await loadWeeklyAttendance();
}
function empAvatar(e) {
    if (e.photo) {
        return '<span class="emp-av"><img src="' + esc(e.photo) + '" alt=""></span>';
    }
    return '<span class="emp-av">' + esc(initials(e.name)) + '</span>';
}
function renderEmployees() {
    const search = $id('empSearch').value.trim().toLowerCase();
    let html = '';
    for (let i = 0; i < employees.length; i++) {
        const e = employees[i];
        if (search !== '' && e.name.toLowerCase().indexOf(search) === -1 && e.id.toLowerCase().indexOf(search) === -1) {
            continue;
        }
        let lastButton = '<button type="button" class="btn emp-btn-pause" data-act="pause"' +
            (e.id === me.id ? ' disabled title="You can’t pause your own account"' : '') + '>Pause</button>';
        if (e.paused) {
            lastButton = '<button type="button" class="btn emp-btn-resume" data-act="resume">Resume</button>';
        }
        html = html + '<tr data-id="' + e.id + '"><td><div class="emp-who">' + empAvatar(e) + '<div><strong>' + esc(e.name) + '</strong><small>' + e.id +
            '</small><span class="tx-role ' + e.role.toLowerCase() + '">' + e.role + '</span>' + (e.paused ? '<span class="tx-role paused">Paused</span>' : '') + '</div></div></td>' +
            '<td class="emp-sales">' + peso(e.sales) + '</td><td>' + e.orders + (e.orders === 1 ? ' order' : ' orders') + '</td>' +
            '<td><div class="emp-actions"><button type="button" class="btn inv-btn-line" data-act="history">History</button>' +
            '<button type="button" class="btn inv-btn-line" data-act="edit">Edit</button>' + lastButton + '</div></td></tr>';
    }
    $id('empRows').innerHTML = html || '<tr><td colspan="4" class="emp-empty">No employees found.</td></tr>';
}
$id('empSearch').addEventListener('input', renderEmployees);

function findEmployee(id) {
    for (let i = 0; i < employees.length; i++) {
        if (employees[i].id === id) {
            return employees[i];
        }
    }
    return null;
}
$id('empRows').addEventListener('click', async function (event) {
    const button = event.target.closest('[data-act]');
    if (!button) {
        return;
    }
    empTarget = findEmployee(button.closest('tr').dataset.id);
    const action = button.dataset.act;
    if (action === 'edit') {
        openEmpForm(empTarget);
    } else if (action === 'history') {
        openEmpHistory(empTarget);
    } else if (action === 'pause') {
        $id('empPauseSub').textContent = empTarget.name + ' · ' + empTarget.id;
        modal('empPauseModal').show();
    } else if (action === 'resume') {
        setPaused(empTarget, false);
    }
});

// Pause / resume (the account and its sales history are never deleted)
async function setPaused(employee, paused) {
    try {
        await api.editEmployee({ id: employee.id, action: paused ? 'pause' : 'resume' });
        toast(employee.name + (paused ? ' was paused.' : ' was resumed.'));
        await loadEmployees();
    } catch (error) {
        toast(error.message, true);
    }
}
$id('empPauseConfirm').addEventListener('click', async function () {
    await setPaused(empTarget, true);
    modal('empPauseModal').hide();
});

// ----- Add / Edit form -----
function adminCount() {
    let count = 0;
    for (let i = 0; i < employees.length; i++) {
        if (employees[i].role === 'Admin') {
            count++;
        }
    }
    return count;
}
function updateEmpForm() {
    // the Admin option is disabled when the store already has 2 admins
    const adminFull = adminCount() >= ADMIN_LIMIT && !(empEditing && empEditing.role === 'Admin');
    document.querySelector('#empRole option[value="Admin"]').disabled = adminFull;
    $id('empRoleHint').textContent = 'Admins: ' + adminCount() + ' of ' + ADMIN_LIMIT + ' used.' +
        (adminFull ? ' Change an admin to Cashier before adding another.' : '');
    // you only need the previous password when you change your OWN password
    const ownAccount = empEditing && empEditing.id === me.id;
    $id('empOldWrap').hidden = !ownAccount;
    $id('empOldLabel').textContent = 'Previous password';
    if (!empEditing) {
        $id('empPinLabel').textContent = 'Password (8 characters)';
    } else if ($id('empRole').value !== empEditing.role) {
        $id('empPinLabel').textContent = 'New password (required for the new role)';
    } else {
        $id('empPinLabel').textContent = 'New password (leave blank to keep)';
    }
}
function openEmpForm(employee) {
    empEditing = employee;
    empPhoto = '';
    empPhotoChanged = false;
    $id('empForm').reset();
    $id('empFormTitle').textContent = employee ? 'Edit employee' : 'Add employee';
    $id('empFormSub').textContent = employee ? employee.name + ' · ' + employee.id : 'New employee account';
    $id('empIdLabel').textContent = employee ? 'Employee ID' : 'Employee ID (auto)';
    $id('empIdField').value = employee ? employee.id : 'Given when saved';
    $id('empSubmit').textContent = employee ? 'Save changes' : 'Add employee';
    if (employee) {
        $id('empName').value = employee.name;
        $id('empPhone').value = employee.phone;
        $id('empRole').value = employee.role;
    }
    $id('empPreview').innerHTML = (employee && employee.photo) ? '<img src="' + esc(employee.photo) + '" alt="">' : '<i class="bi bi-upload"></i>';
    say($id('empFormMsg'), '', false);
    updateEmpForm();
    modal('empFormModal').show();
}
$id('empAddBtn').addEventListener('click', function () { openEmpForm(null); });
$id('empRole').addEventListener('change', updateEmpForm);
$id('empPhone').addEventListener('input', function () {
    $id('empPhone').value = $id('empPhone').value.replace(/\D/g, '');   // digits only
});
$id('empFile').addEventListener('change', function (event) {
    const file = event.target.files[0];
    if (!file) {
        return;
    }
    readPhoto(file, function (dataUrl) {
        empPhoto = dataUrl;
        empPhotoChanged = true;
        $id('empPreview').innerHTML = '<img src="' + dataUrl + '" alt="">';
        say($id('empFormMsg'), '', false);
    }, function () {
        say($id('empFormMsg'), 'Photo must be a JPG or PNG, up to 5 MB.', true);
        event.target.value = '';
    });
});
$id('empForm').addEventListener('submit', async function (event) {
    event.preventDefault();
    // The server checks the rules (duplicate name, phone, 2 admins, 8-character password) and sends a message if needed
    const form = {
        name: $id('empName').value, phone: $id('empPhone').value, role: $id('empRole').value,
        password: $id('empPin').value, old_password: $id('empOld').value
    };
    if (empPhotoChanged) {
        form.photo = empPhoto;
    }
    try {
        if (empEditing) {
            form.id = empEditing.id;
            await api.editEmployee(form);
        } else {
            await api.addEmployee(form);
        }
        modal('empFormModal').hide();
        toast(empEditing ? 'Employee updated.' : 'Employee added.');
        await loadEmployees();
    } catch (error) {
        say($id('empFormMsg'), error.message, true);
    }
});

// ----- Login / logout history, Live Session Timer, Weekly Matrix & Activity Calendar -----
let sessionList = [];
let allSessionsCache = [];
let pfSessionCache = [];
let serverClockOffsetMs = 0;   // server_now - Date.now() to prevent client clock drift
let liveTickTimer = null;

function syncServerClock(answer) {
    if (answer && answer.server_now) {
        const srv = toDate(answer.server_now).getTime();
        if (!Number.isNaN(srv)) {
            serverClockOffsetMs = srv - Date.now();
        }
    }
}
function syncedNowMs() {
    return Date.now() + serverClockOffsetMs;
}
function manilaDateKey(value) {   // "YYYY-MM-DD" in Asia/Manila
    const d = toDate(value);
    const parts = new Intl.DateTimeFormat('en-CA', {
        timeZone: TIME_ZONE, year: 'numeric', month: '2-digit', day: '2-digit'
    }).formatToParts(d);
    const map = {};
    parts.forEach(function (p) { map[p.type] = p.value; });
    return map.year + '-' + map.month + '-' + map.day;
}
function formatDuration(seconds) {   // 29109 -> "08:05:09"
    const total = Math.max(0, Math.floor(seconds));
    const h = Math.floor(total / 3600);
    const m = Math.floor((total % 3600) / 60);
    const s = total % 60;
    return String(h).padStart(2, '0') + ':' + String(m).padStart(2, '0') + ':' + String(s).padStart(2, '0');
}

// Client-side fallback grouping if backend hasn't tagged SHIFT CONT. / MID-SHIFT / AUTO-CLOSED yet
function normalizeSessions(rawList) {
    const list = (rawList || []).map(function (s) {
        return Object.assign({}, s, {
            _workDate: s.work_date || manilaDateKey(s.login_at),
            _startMs: toDate(s.login_at).getTime(),
            _endMs: s.logout_at ? toDate(s.logout_at).getTime() : null
        });
    });

    const byEmpDay = {};
    list.forEach(function (s) {
        const key = (s.employee_id || '') + '|' + s._workDate;
        if (!byEmpDay[key]) { byEmpDay[key] = []; }
        byEmpDay[key].push(s);
    });

    Object.keys(byEmpDay).forEach(function (key) {
        const daySessions = byEmpDay[key].slice().sort(function (a, b) { return a._startMs - b._startMs; });
        const firstId = daySessions[0].session_id || daySessions[0]._startMs;
        const lastSession = daySessions[daySessions.length - 1];
        const lastId = lastSession.session_id || lastSession._startMs;
        const anyActive = daySessions.some(function (x) { return x.logout_at === null; });

        daySessions.forEach(function (s) {
            const id = s.session_id || s._startMs;
            const durSec = s._endMs !== null ? Math.round((s._endMs - s._startMs) / 1000) : null;

            if (id !== firstId) {
                s._loginStatus = 'SHIFT CONT.';
            } else {
                s._loginStatus = (s.login_status && s.login_status !== 'SHIFT CONT.')
                    ? s.login_status
                    : 'ON TIME';
            }

            if (s.logout_at === null) {
                s._logoutStatus = 'ACTIVE';
            } else if (durSec !== null && durSec < 1) {
                s._logoutStatus = 'AUTO-CLOSED';
            } else if (anyActive || id !== lastId) {
                s._logoutStatus = 'MID-SHIFT';
            } else {
                s._logoutStatus = s.logout_status || 'ON TIME';
            }
        });
    });

    return list;
}

function sessionRows(list) {
    const normalized = normalizeSessions(list);
    return normalized.map(function (s) {
        const active = (s.logout_at === null);
        const seconds = active
            ? Math.max(0, Math.floor((syncedNowMs() - s._startMs) / 1000))
            : Math.max(0, Number(s.seconds || 0));
        return {
            workDate: s._workDate,
            dateLabel: longDate(s.login_at),
            loginTime: clockTime(s.login_at),
            loginStatus: s._loginStatus,
            logoutTime: active ? 'Active' : clockTime(s.logout_at),
            duration: formatDuration(seconds),
            logoutStatus: s._logoutStatus,
            active: active,
            startMs: s._startMs
        };
    });
}

const CHIP_CLASS = {
    'EARLY': 'early',
    'ON TIME': 'ontime',
    'LATE': 'late',
    'O.T.': 'late',
    'EARLY OUT': 'late',
    'ACTIVE': 'active-chip',
    'SHIFT CONT.': 'cont',
    'MID-SHIFT': 'cont',
    'AUTO-CLOSED': 'autoclosed'
};

function statusChip(status) {
    if (!status || status === '-') {
        return '-';
    }
    const cls = CHIP_CLASS[status] || 'cont';
    return '<span class="emp-chip ' + cls + '">' + esc(status) + '</span>';
}

function sessionTable(rows) {
    let html = '';
    for (let i = 0; i < rows.length; i++) {
        const r = rows[i];
        html += '<tr class="' + (r.active ? 'emp-active' : '') + '">' +
            '<td>' + r.dateLabel + '</td>' +
            '<td>' + r.loginTime + '</td>' +
            '<td>' + statusChip(r.loginStatus) + '</td>' +
            '<td>' + (r.active ? '<b class="emp-live">ACTIVE</b>' : r.logoutTime) + '</td>' +
            '<td' + (r.active ? ' class="emp-dur-live" data-live-start="' + r.startMs + '"' : '') + '>' + r.duration + '</td>' +
            '<td>' + statusChip(r.logoutStatus) + '</td>' +
            '</tr>';
    }
    return html || '<tr><td colspan="6" class="emp-empty">No matching sessions.</td></tr>';
}

function renderProfileSessions() {
    const dateFilter = $id('pfDateFilter').value;
    const statusFilter = $id('pfStatusFilter').value;
    let rows = sessionRows(pfSessionCache);
    if (dateFilter) {
        rows = rows.filter(function (r) { return r.workDate === dateFilter; });
    }
    if (statusFilter !== 'ALL') {
        rows = rows.filter(function (r) {
            return statusFilter === 'ACTIVE'
                ? r.active
                : r.loginStatus === statusFilter || r.logoutStatus === statusFilter;
        });
    }
    $id('pfRows').innerHTML = sessionTable(rows);
    $id('pfFilterReset').hidden = !dateFilter && statusFilter === 'ALL';
    startSessionTickerIfNeeded();
}
$id('pfDateFilter').addEventListener('change', renderProfileSessions);
$id('pfStatusFilter').addEventListener('change', renderProfileSessions);
$id('pfFilterReset').addEventListener('click', function () {
    $id('pfDateFilter').value = '';
    $id('pfStatusFilter').value = 'ALL';
    renderProfileSessions();
});

// ----- Live 1-second session ticker with clean lifecycle -----
function stopSessionTicker() {
    if (liveTickTimer !== null) {
        clearInterval(liveTickTimer);
        liveTickTimer = null;
    }
    const badge = $id('pfLiveBadge');
    if (badge) { badge.hidden = true; }
}

function updateLiveTimers() {
    const cells = document.querySelectorAll('[data-live-start]');
    const onProfile = VIEWS.profile && !VIEWS.profile.hidden;
    const modalOpen = $id('empHistModal') && $id('empHistModal').classList.contains('show');

    if (cells.length === 0 || (!onProfile && !modalOpen)) {
        stopSessionTicker();
        return;
    }

    const now = syncedNowMs();
    let ownActiveStart = null;
    cells.forEach(function (cell) {
        const startMs = Number(cell.dataset.liveStart);
        if (!Number.isNaN(startMs)) {
            cell.textContent = formatDuration((now - startMs) / 1000);
            if (cell.closest('#pfRows') && ownActiveStart === null) {
                ownActiveStart = startMs;
            }
        }
    });

    const badge = $id('pfLiveBadge');
    const timerEl = $id('pfLiveTimer');
    if (badge && timerEl) {
        if (onProfile && ownActiveStart !== null) {
            badge.hidden = false;
            timerEl.textContent = formatDuration((now - ownActiveStart) / 1000);
        } else {
            badge.hidden = true;
        }
    }
}

function startSessionTickerIfNeeded() {
    stopSessionTicker();
    const cells = document.querySelectorAll('[data-live-start]');
    if (cells.length > 0) {
        updateLiveTimers();
        liveTickTimer = setInterval(updateLiveTimers, 1000);
    }
}

// Clean up timer when Employee History modal closes
if ($id('empHistModal')) {
    $id('empHistModal').addEventListener('hidden.bs.modal', function () {
        $id('empHistRows').innerHTML = '';
        startSessionTickerIfNeeded();
    });
}

// ----- CSV Export (syncs with updated columns & live durations) -----
function downloadSessions(fileName, list) {
    const head = ['Date', 'Login time', 'Arrival status', 'Logout time', 'Duration', 'Departure status'];
    const body = sessionRows(list || sessionList).map(function (r) {
        return [r.dateLabel, r.loginTime, r.loginStatus, r.logoutTime, r.duration, r.logoutStatus];
    });
    downloadCsv(fileName, [head].concat(body));
}

async function openEmpHistory(employee, filterDate) {
    const sub = employee.name + ' · ' + employee.id + (filterDate ? ' · ' + longDate(filterDate + 'T00:00:00+08:00') : ' · Login and logout');
    $id('empHistSub').textContent = sub;
    $id('empHistRows').innerHTML = '<tr><td colspan="6">Loading...</td></tr>';
    modal('empHistModal').show();
    try {
        const answer = await api.getSessions(employee.id);
        syncServerClock(answer);
        sessionList = answer.data || [];
        let rows = sessionRows(sessionList);
        if (filterDate) {
            rows = rows.filter(function (r) { return r.workDate === filterDate; });
        }
        $id('empHistRows').innerHTML = sessionTable(rows);
        startSessionTickerIfNeeded();
    } catch (error) {
        $id('empHistRows').innerHTML = '<tr><td colspan="6">' + esc(error.message) + '</td></tr>';
    }
}
$id('empDownload').addEventListener('click', function () {
    downloadSessions(empTarget.id + '-session-history.csv', sessionList);
});

// ----- Admin Mon–Fri Weekly Table & Tinted Activity Calendar -----
let attSelectedDate = manilaDateKey(new Date());
let attWeekMonday = getMondayOf(attSelectedDate);
let attCalYear = Number(attSelectedDate.slice(0, 4));
let attCalMonth = Number(attSelectedDate.slice(5, 7)) - 1;

function parseYmd(ymd) {
    const p = ymd.split('-').map(Number);
    return new Date(Date.UTC(p[0], p[1] - 1, p[2], 12, 0, 0));
}
function formatYmd(dateObj) {
    return dateObj.toISOString().slice(0, 10);
}
function addDaysYmd(ymd, days) {
    const d = parseYmd(ymd);
    d.setUTCDate(d.getUTCDate() + days);
    return formatYmd(d);
}
function getMondayOf(ymd) {
    const d = parseYmd(ymd);
    const day = d.getUTCDay(); // 0=Sun..6=Sat
    const diff = (day === 0) ? -6 : (1 - day);
    d.setUTCDate(d.getUTCDate() + diff);
    return formatYmd(d);
}

async function loadWeeklyAttendance() {
    if (!isAdmin() || !$id('attMatrixRows')) {
        return;
    }
    try {
        const answer = await api.getAllSessions();
        syncServerClock(answer);
        allSessionsCache = normalizeSessions(answer.data || []);
    } catch (error) {
        allSessionsCache = [];
    }
    renderWeeklyMatrix();
    renderActivityCalendar();
}

function renderWeeklyMatrix() {
    if (!isAdmin() || !$id('attMatrixRows')) {
        return;
    }
    const days = [];
    const dayNames = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri'];
    for (let i = 0; i < 5; i++) {
        days.push(addDaysYmd(attWeekMonday, i));
    }

    const startD = parseYmd(days[0]).toLocaleDateString('en-US', { timeZone: 'UTC', month: 'short', day: 'numeric' });
    const endD = parseYmd(days[4]).toLocaleDateString('en-US', { timeZone: 'UTC', month: 'short', day: 'numeric', year: 'numeric' });
    $id('attWeekLabel').textContent = startD + ' – ' + endD;

    // Header columns with selected-date cue
    let headHtml = '<th scope="col" class="text-start">Employee</th>';
    for (let i = 0; i < 5; i++) {
        const dObj = parseYmd(days[i]);
        const shortNum = dObj.toLocaleDateString('en-US', { timeZone: 'UTC', month: 'numeric', day: 'numeric' });
        const selCls = (days[i] === attSelectedDate) ? ' class="is-selected-col"' : '';
        headHtml += '<th scope="col"' + selCls + '>' + dayNames[i] + ' <small class="d-block fw-normal">' + shortNum + '</small></th>';
    }
    $id('attMatrixHead').innerHTML = headHtml;

    // Index sessions by employee_id + workDate
    const map = {};
    allSessionsCache.forEach(function (s) {
        const k = s.employee_id + '|' + s._workDate;
        if (!map[k]) { map[k] = []; }
        map[k].push(s);
    });

    if (employees.length === 0) {
        $id('attMatrixRows').innerHTML = '<tr><td colspan="6" class="emp-empty">No employees found.</td></tr>';
        return;
    }

    let bodyHtml = '';
    employees.forEach(function (emp) {
        bodyHtml += '<tr><td class="text-start"><button type="button" class="att-emp-btn" data-att-emp="' + esc(emp.id) + '">' +
            esc(emp.name) + '</button><small class="d-block text-muted">' + esc(emp.id) + ' · ' + esc(emp.role) + '</small></td>';

        for (let i = 0; i < 5; i++) {
            const dateStr = days[i];
            const selCls = (dateStr === attSelectedDate) ? ' class="is-selected-col"' : '';
            const list = (map[emp.id + '|' + dateStr] || []).slice().sort(function (a, b) { return a._startMs - b._startMs; });

            if (list.length === 0) {
                bodyHtml += '<td' + selCls + '><button type="button" class="att-cell-btn" data-att-emp="' + esc(emp.id) +
                    '" data-att-date="' + dateStr + '"><span class="emp-chip cont">Off</span></button></td>';
                continue;
            }

            const first = list[0];
            const last = list[list.length - 1];
            const active = list.some(function (x) { return x.logout_at === null; });
            const inStr = clockTime(first.login_at);
            const outStr = active ? 'Now' : clockTime(last.logout_at);
            const badge = active ? 'ACTIVE' : (first._loginStatus || 'ON TIME');

            bodyHtml += '<td' + selCls + '><button type="button" class="att-cell-btn" data-att-emp="' + esc(emp.id) +
                '" data-att-date="' + dateStr + '" title="Inspect sessions for ' + dateStr + '">' +
                '<span class="att-cell-time">' + inStr + ' – ' + outStr + '</span>' +
                statusChip(badge) + '</button></td>';
        }
        bodyHtml += '</tr>';
    });
    $id('attMatrixRows').innerHTML = bodyHtml;
}

function renderActivityCalendar() {
    if (!isAdmin() || !$id('attCalGrid')) {
        return;
    }
    const monthDate = new Date(Date.UTC(attCalYear, attCalMonth, 1, 12, 0, 0));
    $id('attCalMonth').textContent = monthDate.toLocaleDateString('en-US', { timeZone: 'UTC', month: 'long', year: 'numeric' });

    // Collect recorded & active dates
    const recordedDates = {};
    const activeDates = {};
    allSessionsCache.forEach(function (s) {
        recordedDates[s._workDate] = true;
        if (s.logout_at === null) {
            activeDates[s._workDate] = true;
        }
    });

    const firstWeekday = monthDate.getUTCDay(); // 0..6
    const startCellDate = new Date(Date.UTC(attCalYear, attCalMonth, 1 - firstWeekday, 12, 0, 0));
    let html = '';

    for (let i = 0; i < 42; i++) {
        const d = new Date(startCellDate);
        d.setUTCDate(startCellDate.getUTCDate() + i);
        const ymd = formatYmd(d);
        const inMonth = (d.getUTCMonth() === attCalMonth);
        const classes = ['att-cal-day'];
        if (!inMonth) { classes.push('is-outside'); }
        if (activeDates[ymd]) { classes.push('has-active'); }
        else if (recordedDates[ymd]) { classes.push('has-session'); }
        if (ymd === attSelectedDate) { classes.push('is-selected'); }

        html += '<button type="button" class="' + classes.join(' ') + '" data-cal-date="' + ymd +
            '" aria-pressed="' + (ymd === attSelectedDate) + '">' + d.getUTCDate() + '</button>';
    }
    $id('attCalGrid').innerHTML = html;
    $id('attCalPopover').hidden = true;
}

function showActivityPopup(ymd) {
    const sessions = allSessionsCache.filter(function (s) { return s._workDate === ymd; });
    const employeeIds = {};
    let active = 0;
    sessions.forEach(function (s) {
        employeeIds[s.employee_id] = true;
        if (s.logout_at === null) {
            active++;
        }
    });
    const present = Object.keys(employeeIds).length;
    const dateLabel = parseYmd(ymd).toLocaleDateString('en-US', {
        timeZone: 'UTC', weekday: 'short', month: 'short', day: 'numeric'
    });
    const content = sessions.length === 0
        ? '<p class="att-popover-empty">No recorded sessions for this date.</p>'
        : '<div class="att-popover-stats">' +
            '<div class="att-popover-stat"><strong>' + present + '</strong><span>Employees</span></div>' +
            '<div class="att-popover-stat"><strong>' + sessions.length + '</strong><span>Sessions</span></div>' +
            '<div class="att-popover-stat"><strong>' + active + '</strong><span>Active</span></div>' +
            '</div>';

    $id('attCalPopover').innerHTML =
        '<div class="att-popover-head"><strong>' + dateLabel + '</strong>' +
        '<button type="button" class="att-popover-close" id="attCalPopoverClose" aria-label="Close activity details">&times;</button></div>' +
        content;
    $id('attCalPopover').hidden = false;
    $id('attCalPopoverClose').addEventListener('click', function () {
        $id('attCalPopover').hidden = true;
    });
}

if ($id('attPrevWeek')) {
    $id('attPrevWeek').addEventListener('click', function () {
        attWeekMonday = addDaysYmd(attWeekMonday, -7);
        attSelectedDate = attWeekMonday;
        attCalYear = Number(attSelectedDate.slice(0, 4));
        attCalMonth = Number(attSelectedDate.slice(5, 7)) - 1;
        renderWeeklyMatrix();
        renderActivityCalendar();
    });
    $id('attNextWeek').addEventListener('click', function () {
        attWeekMonday = addDaysYmd(attWeekMonday, 7);
        attSelectedDate = attWeekMonday;
        attCalYear = Number(attSelectedDate.slice(0, 4));
        attCalMonth = Number(attSelectedDate.slice(5, 7)) - 1;
        renderWeeklyMatrix();
        renderActivityCalendar();
    });
    $id('attThisWeek').addEventListener('click', function () {
        attSelectedDate = manilaDateKey(new Date());
        attWeekMonday = getMondayOf(attSelectedDate);
        attCalYear = Number(attSelectedDate.slice(0, 4));
        attCalMonth = Number(attSelectedDate.slice(5, 7)) - 1;
        renderWeeklyMatrix();
        renderActivityCalendar();
    });
    $id('attCalPrev').addEventListener('click', function () {
        attCalMonth--;
        if (attCalMonth < 0) { attCalMonth = 11; attCalYear--; }
        renderActivityCalendar();
    });
    $id('attCalNext').addEventListener('click', function () {
        attCalMonth++;
        if (attCalMonth > 11) { attCalMonth = 0; attCalYear++; }
        renderActivityCalendar();
    });
    $id('attCalGrid').addEventListener('click', function (event) {
        const btn = event.target.closest('[data-cal-date]');
        if (!btn) { return; }
        attSelectedDate = btn.dataset.calDate;
        attWeekMonday = getMondayOf(attSelectedDate);
        attCalYear = Number(attSelectedDate.slice(0, 4));
        attCalMonth = Number(attSelectedDate.slice(5, 7)) - 1;
        renderWeeklyMatrix();
        renderActivityCalendar();
        showActivityPopup(attSelectedDate);
    });
    $id('attMatrixRows').addEventListener('click', function (event) {
        const btn = event.target.closest('[data-att-emp]');
        if (!btn) { return; }
        empTarget = findEmployee(btn.dataset.attEmp);
        if (!empTarget) { return; }
        openEmpHistory(empTarget, btn.dataset.attDate || null);
    });
}

/* ============================================================
   8. AUDIT LOG (admin only)
   ============================================================ */

let audits = [];
let auditTotal = 0;
let auFilter = 'All';

async function loadAudits() {
    const answer = await api.getAudits(auFilter, $id('auSearch').value.trim());
    audits = answer.data;
    auditTotal = answer.total;
    renderAudits();
}
function renderAudits() {
    let html = '';
    for (let i = 0; i < audits.length; i++) {
        const a = audits[i];
        html = html + '<tr><td class="au-id">' + a.id + '</td><td class="au-activity">' + esc(a.details) + '</td>' +
            '<td><div class="emp-who"><span class="emp-av tx-av">' + esc(initials(a.by)) + '</span><div><strong>' + esc(a.by) +
            '</strong><span class="tx-role ' + a.role.toLowerCase() + '">' + a.role + '</span></div></div></td>' +
            '<td><button type="button" class="btn btn-bne btn-bne-plum btn-sm" data-audit-id="' + a.id + '">View detail</button></td></tr>';
    }
    $id('auRows').innerHTML = html || '<tr><td colspan="4" class="emp-empty">No audit entries found.</td></tr>';
    $id('auFoot').textContent = 'Showing ' + audits.length + ' of ' + auditTotal + ' audit entries';
}
$id('auSearch').addEventListener('input', delay(function () { loadAudits().catch(function (e) { toast(e.message, true); }); }, 300));
$id('auPills').addEventListener('click', function (event) {
    const pill = event.target.closest('button');
    if (!pill) {
        return;
    }
    auFilter = pill.dataset.cat;
    $all('button', $id('auPills')).forEach(function (b) { b.setAttribute('aria-pressed', b === pill); });
    loadAudits().catch(function (e) { toast(e.message, true); });
});
$id('auRows').addEventListener('click', function (event) {
    const button = event.target.closest('[data-audit-id]');
    if (!button) {
        return;
    }
    let audit = null;
    for (let i = 0; i < audits.length; i++) {
        if (audits[i].id === button.dataset.auditId) {
            audit = audits[i];
        }
    }
    const facts = [
        ['Date and time', longDate(audit.when) + ', ' + clockTime(audit.when)],
        ['Action', audit.action],
        ['Category', audit.module],
        ['Status', audit.ok ? 'Success' : 'Failed'],
        ['Before', audit.before || '—'],
        ['After', audit.after || '—']
    ];
    let html = '';
    for (let i = 0; i < facts.length; i++) {
        html = html + '<div class="col"><div class="inv-box h-100"><small>' + facts[i][0] + '</small><b>' + esc(facts[i][1]) + '</b></div></div>';
    }
    $id('auDTitle').textContent = 'Audit details · ' + audit.id;
    $id('auDFacts').innerHTML = html;
    modal('auDetails').show();
});

/* ============================================================
   9. MY PROFILE
   ============================================================ */

let pfPhoto = '';            // the photo shown on the profile page
let pfPhotoChanged = false;

function renderPfPhoto() {
    const box = $id('pfAvatar');
    box.innerHTML = pfPhoto ? '<img src="' + esc(pfPhoto) + '" alt="">' : esc(initials(me.name));
    $id('pfPhotoLabel').textContent = pfPhoto ? 'Change photo' : 'Add photo';
    $id('pfPhotoRemove').hidden = !pfPhoto;
}
async function fillProfile() {
    pfPhoto = me.photo || '';
    pfPhotoChanged = false;
    renderPfPhoto();
    $id('pfCardName').textContent = me.name;
    $id('pfCardMeta').textContent = me.id + ' · ' + me.role;
    // cashiers see their details, read-only
    $id('pfRoName').textContent = me.name;
    $id('pfRoId').textContent = me.id;
    $id('pfRoRole').textContent = me.role;
    $id('pfRoCreated').textContent = longDate(me.created);
    // admins can edit
    $id('pfName').value = me.name;
    $id('pfPhone').value = me.phone;
    $id('pfOld').value = '';
    $id('pfSecret').value = '';
    $id('pfOld').type = 'password';
    $id('pfSecret').type = 'password';
    $id('pfShow').checked = false;
    $id('pfOldWrap').hidden = !isAdmin();
    $id('pfSave').hidden = !isAdmin();
    say($id('pfMsg'), '', false);
    try {
        const answer = await api.getSessions(me.id);
        syncServerClock(answer);
        pfSessionCache = answer.data || [];
        sessionList = pfSessionCache;
        renderProfileSessions();
    } catch (error) {
        $id('pfRows').innerHTML = '<tr><td colspan="6">' + esc(error.message) + '</td></tr>';
    }
}
$id('pfShow').addEventListener('change', function () {
    const type = $id('pfShow').checked ? 'text' : 'password';
    $id('pfOld').type = type;
    $id('pfSecret').type = type;
});
$id('pfPhone').addEventListener('input', function () {
    $id('pfPhone').value = $id('pfPhone').value.replace(/\D/g, '');
});
$id('pfFile').addEventListener('change', function (event) {
    const file = event.target.files[0];
    event.target.value = '';
    if (!file) {
        return;
    }
    readPhoto(file, function (dataUrl) {
        pfPhoto = dataUrl;
        pfPhotoChanged = true;
        renderPfPhoto();
        say($id('pfMsg'), '', false);
    }, function () {
        say($id('pfMsg'), 'Photo must be a JPG or PNG, up to 5 MB.', true);
    });
});
$id('pfPhotoRemove').addEventListener('click', function () {
    pfPhoto = '';
    pfPhotoChanged = true;
    renderPfPhoto();
});
$id('pfForm').addEventListener('submit', async function (event) {
    event.preventDefault();
    if (!isAdmin()) {
        return;   // cashiers cannot edit their account
    }
    const form = {
        action: 'profile', name: $id('pfName').value, phone: $id('pfPhone').value,
        password: $id('pfSecret').value, old_password: $id('pfOld').value
    };
    if (pfPhotoChanged) {
        form.photo = pfPhoto;
    }
    try {
        const answer = await api.editEmployee(form);
        me.name = answer.data.name;
        me.phone = answer.data.phone;
        me.photo = answer.data.photo;
        paintUser();
        await fillProfile();
        say($id('pfMsg'), 'Profile saved.', false);
    } catch (error) {
        say($id('pfMsg'), error.message, true);
    }
});
$id('pfDownload').addEventListener('click', function () {
    downloadSessions(me.id + '-session-history.csv', pfSessionCache);
});

/* ============================================================
   10. CUSTOMER RECEIPT PAGE (opened by scanning the QR code on a phone)
   ============================================================ */

// Shows only the receipt: the address ends with ?token=...
async function showCustomerReceipt(token) {
    let receipt = null;
    try {
        const answer = await api.getReceipt(token);
        receipt = answer.receipt;
    } catch (error) {
        receipt = null;
    }

    // The receipt page has its own small style. The rest of the app is hidden.
    const style = document.createElement('style');
    style.textContent = 'body > *:not(#receiptView) { display: none !important; }' +
        'body { margin: 0; background: #F7F4F2 !important; overflow-x: hidden; overflow-y: auto !important; }' +
        '#receiptView { max-width: 420px; margin: 24px auto; padding: 0 12px; font-family: Inter, system-ui, sans-serif; color: #361929; }' +
        '#receiptPaper { padding: 24px; background: #fff; border-radius: 12px; }' +
        '#receiptView h1 { margin: 0 0 4px; font-size: 1.3rem; text-align: center; }' +
        '#receiptView .c { text-align: center; font-size: .9rem; }' +
        '#receiptView .r { display: flex; justify-content: space-between; gap: 12px; margin: 8px 0; }' +
        '#receiptView small { display: block; color: #6b5262; }' +
        '#receiptView .w { margin: -4px 0 8px; font-size: .8rem; color: #6b5262; }' +
        '#receiptView hr { border: 0; border-top: 1px dashed #b9aab2; }' +
        '#receiptView .note { font-size: .8rem; color: #6b5262; }' +
        '#receiptView .dl { display: flex; gap: 10px; margin-top: 14px; }' +
        '#receiptView .dl button { flex: 1; min-height: 46px; border: 0; border-radius: 10px; background: #D57600; color: #361929; font: 600 .95rem Inter, system-ui, sans-serif; }' +
        '#receiptView .dl button:disabled { opacity: .6; }' +
        '#receiptView .dl-msg { margin: 8px 0 0; text-align: center; font-size: .85rem; color: #6b5262; }';
    document.head.appendChild(style);

    let body = '<p>This receipt link is not valid.</p>';
    if (receipt) {
        let lines = '';
        for (let i = 0; i < receipt.lines.length; i++) {
            const l = receipt.lines[i];
            lines = lines + '<div class="r"><span>' + esc(l.name) + '<small>' + l.qty + ' × ' + peso(l.unit) + (l.discount ? ', ' + l.discount + '% off' : '') +
                '</small></span><b>' + peso(l.net) + '</b></div><p class="w">' + esc(l.warranty) + '</p>';
        }
        body = '<h1>' + esc(STORE.name) + '</h1><p class="c">' + esc(STORE.address) + '<br>' + esc(STORE.contact) + '</p>' +
            '<p class="c"><b>Sales receipt</b><br>Order #' + receipt.order_no + ' · ' + esc(receipt.date) + '<br>Cashier: ' + esc(receipt.cashier) + '</p><hr>' +
            lines + '<hr><div class="r"><b>Total</b><b>' + peso(receipt.total) + '</b></div>' +
            '<div class="r"><span>Payment</span><span>' + esc(receipt.payment) + '</span></div>' +
            '<p class="c note">Prices include 12% VAT. Keep this receipt for warranty claims.</p>';
    }
    const view = document.createElement('main');
    view.id = 'receiptView';
    view.innerHTML = '<div id="receiptPaper">' + body + '</div>' + (receipt ?
        '<div class="dl"><button type="button" id="dlPng">Download image</button><button type="button" id="dlPdf">Download PDF</button></div>' +
        '<p class="dl-msg" id="dlMsg" role="status"></p>' : '');
    document.body.prepend(view);
    document.title = 'Receipt';
    if (receipt) {
        setupReceiptDownloads(receipt.order_no);
    }
}

// The download buttons load their helper libraries (html2canvas, jsPDF) from a CDN
const loadedScripts = {};
function loadScript(src) {
    if (!loadedScripts[src]) {
        loadedScripts[src] = new Promise(function (resolve, reject) {
            const tag = document.createElement('script');
            tag.src = src;
            tag.onload = resolve;
            tag.onerror = function () {
                delete loadedScripts[src];   // so the next tap can try again
                tag.remove();
                reject(new Error('Could not load ' + src));
            };
            document.head.appendChild(tag);
        });
    }
    return loadedScripts[src];
}

// Gives a file to the browser. A blob link is more reliable on phones than a data: link.
function saveBlob(blob, name) {
    const url = URL.createObjectURL(blob);
    const link = document.createElement('a');
    link.href = url;
    link.download = name;
    link.rel = 'noopener';
    document.body.appendChild(link);
    link.click();
    link.remove();
    setTimeout(function () { URL.revokeObjectURL(url); }, 60000);
}

function setupReceiptDownloads(orderNo) {
    const fileName = 'receipt-' + orderNo;
    const HTML2CANVAS = 'https://cdn.jsdelivr.net/npm/html2canvas@1.4.1/dist/html2canvas.min.js';
    const JSPDF = 'https://cdn.jsdelivr.net/npm/jspdf@2.5.1/dist/jspdf.umd.min.js';
    // Settings tried in order, until one gives a real picture
    const ATTEMPTS = [
        { scale: 2 },
        { scale: 1 },
        { scale: 1, foreignObjectRendering: true }
    ];
    let picture = null;   // the receipt picture: made once, then reused

    function canvasIsGood(canvas) {
        return !!canvas && canvas.width > 1 && canvas.height > 1 &&
            canvas.toDataURL('image/png').length > 1000;   // an empty canvas gives only "data:,"
    }

    // html2canvas draws a copy of the page inside a hidden iframe. Two things look different there:
    // 1) The logo is an inline SVG. html2canvas redraws inline SVGs badly (it came out enlarged,
    //    shifted right and cut off), so in the copy each SVG is swapped for an <img> of the same
    //    SVG, sized to match the live one. An <img> is drawn exactly like the screen shows it.
    // 2) The phone browser enlarges the text in that copy ("text autosizing"), which pushes the lines apart.
    function fixClone(doc) {
        const live = $id('receiptPaper').querySelectorAll('svg');
        const copy = doc.getElementById('receiptPaper').querySelectorAll('svg');
        for (let i = 0; i < copy.length && i < live.length; i++) {
            const box = live[i].getBoundingClientRect();
            const svg = live[i].cloneNode(true);
            svg.setAttribute('xmlns', 'http://www.w3.org/2000/svg');
            svg.setAttribute('width', box.width);
            svg.setAttribute('height', box.height);
            const img = doc.createElement('img');
            img.src = 'data:image/svg+xml;charset=utf-8,' + encodeURIComponent(new XMLSerializer().serializeToString(svg));
            img.alt = '';
            img.width = box.width;
            img.height = box.height;
            img.style.cssText = 'display:block;margin:0 auto 10px;width:' + box.width + 'px;height:' + box.height + 'px';
            copy[i].replaceWith(img);
        }
        doc.documentElement.style.webkitTextSizeAdjust = '100%';
        doc.documentElement.style.textSizeAdjust = '100%';
    }

    async function makePicture() {
        await loadScript(HTML2CANVAS);
        if (document.fonts && document.fonts.ready) {
            await document.fonts.ready;
        }
        let last = 'nothing';
        for (let i = 0; i < ATTEMPTS.length; i++) {
            try {
                const options = Object.assign({ backgroundColor: '#ffffff', onclone: fixClone, scrollX: -window.scrollX, scrollY: -window.scrollY }, ATTEMPTS[i]);
                const canvas = await html2canvas($id('receiptPaper'), options);
                last = canvas ? (canvas.width + 'x' + canvas.height) : 'no canvas';
                if (canvasIsGood(canvas)) {
                    return { canvas: canvas, scale: ATTEMPTS[i].scale };
                }
            } catch (error) {
                last = (error && error.message) || String(error);
            }
        }
        throw new Error('Empty picture (' + last + ')');
    }

    function takePicture() {
        if (!picture) {
            picture = makePicture();
            picture.catch(function () { picture = null; });   // allow a retry
        }
        return picture;   // resolves to { canvas, scale }
    }

    function canvasToBlob(canvas) {
        return new Promise(function (resolve, reject) {
            canvas.toBlob(function (blob) {
                if (blob) {
                    resolve(blob);
                    return;
                }
                try {   // some phones return nothing here: build the file from the data link instead
                    const bin = atob(canvas.toDataURL('image/png').split(',')[1]);
                    const bytes = new Uint8Array(bin.length);
                    for (let i = 0; i < bin.length; i++) {
                        bytes[i] = bin.charCodeAt(i);
                    }
                    resolve(new Blob([bytes], { type: 'image/png' }));
                } catch (error) {
                    reject(new Error('Could not make the picture'));
                }
            }, 'image/png');
        });
    }

    async function run(button, job) {
        button.disabled = true;
        $id('dlMsg').textContent = 'Preparing your receipt...';
        try {
            await job();
            $id('dlMsg').textContent = 'Saved to your device. Check your Downloads folder.';
        } catch (error) {
            console.error('Receipt download failed:', error);
            if (error && String(error.message).indexOf('Could not load') === 0) {
                $id('dlMsg').textContent = 'Could not load the download tool. Check your internet connection and try again.';
            } else {
                $id('dlMsg').textContent = 'Could not create the file. Please try again. (' +
                    ((error && (error.name + ': ' + error.message)) || String(error)) + ')';
            }
        }
        button.disabled = false;
    }

    $id('dlPng').addEventListener('click', function (event) {
        run(event.currentTarget, async function () {
            const shot = await takePicture();
            saveBlob(await canvasToBlob(shot.canvas), fileName + '.png');
        });
    });

    $id('dlPdf').addEventListener('click', function (event) {
        run(event.currentTarget, async function () {
            const shot = await takePicture();
            await loadScript(JSPDF);
            const width = shot.canvas.width / shot.scale;
            const height = shot.canvas.height / shot.scale;
            const pdf = new window.jspdf.jsPDF({ unit: 'pt', format: [width, height], orientation: width > height ? 'l' : 'p' });
            pdf.addImage(shot.canvas.toDataURL('image/png'), 'PNG', 0, 0, width, height);
            saveBlob(pdf.output('blob'), fileName + '.pdf');
        });
    });

    // Get everything ready in the background, so the download starts right when the button is tapped
    setTimeout(function () {
        takePicture().catch(function () { /* the button shows the message if it still fails */ });
        loadScript(JSPDF).catch(function () { });
    }, 500);
}

/* ============================================================
   START
   ============================================================ */
const receiptToken = new URLSearchParams(location.search).get('token');
if (receiptToken) {
    showCustomerReceipt(receiptToken);   // a customer scanned the QR code
} else {

    // check if the user has a valid PHP session
    function restoreSession() {
        api.checkSession().then(function (answer) {
            return startApp(answer.user, true);
        }).catch(function (error) {
            // No valid PHP session: reveal the normal landing screen.
            document.body.classList.remove('session-checking');
            landing.classList.add('active');
            if (error.code === 'DATABASE_UNAVAILABLE') {
                showDatabaseConnectionDialog(restoreSession);
            }
        });
    }
    restoreSession();
}