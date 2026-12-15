(function () {
    const SHORTCUTS = [
        { key: 'F1', label: 'Open Help Center', roles: ['admin', 'cashier'], action: 'help' },
        { key: '/', label: 'Focus Search / Scan Bar', roles: ['admin', 'cashier'], action: 'search' },
        { key: 'Esc', label: 'Close Modal / Cancel', roles: ['admin', 'cashier'], action: 'escape' },
        { key: 'Enter', label: 'Confirm / Submit Form', roles: ['admin', 'cashier'], action: 'submit' },
        { key: 'Ctrl+S', label: 'Save Changes', roles: ['admin', 'cashier'], action: 'save' },
        { key: '?', label: 'Show Shortcut Cheat Sheet', roles: ['admin', 'cashier'], action: 'cheatSheet' },
        { key: 'F2', label: 'Open POS / Start a Sale', roles: ['cashier'], action: 'newSale' },
        { key: 'F4', label: 'Proceed to Checkout', roles: ['cashier'], action: 'checkout' },
        { key: 'Alt+D', label: 'Apply Discount', roles: ['cashier'], action: 'discount' },
        { key: 'Alt+H', label: 'Hold / Park Order', roles: ['cashier'], action: 'holdOrder' },
        { key: 'Delete', label: 'Void Focused Cart Item', roles: ['cashier'], action: 'voidItem' },
        { key: 'Alt+N', label: 'Add New Record', roles: ['admin'], action: 'newRecord' },
        { key: 'Alt+E', label: 'Export Dashboard Report', roles: ['admin'], action: 'exportReport' },
        { key: 'Alt+1..9', label: 'Switch Sidebar Module', roles: ['admin', 'cashier'], action: 'switchModule' }
    ];

    function currentRole() {
        return String(window.USER_ROLE || 'cashier').toLowerCase();
    }

    function isVisible(element) {
        return !!element && !element.closest('[hidden]') && element.getClientRects().length > 0;
    }

    function findVisible(selector) {
        return Array.prototype.find.call(document.querySelectorAll(selector), isVisible) || null;
    }

    function clickIfPresent(selector, event) {
        const element = findVisible(selector);
        if (element) {
            event.preventDefault();
            element.click();
        }
    }

    function runAction(action, event) {
        switch (action) {
            case 'help':
                clickIfPresent('[data-view="help"]', event);
                break;
            case 'search': {
                const input = findVisible('[data-shortcut="search"], #searchInput');
                if (input) {
                    event.preventDefault();
                    input.focus();
                }
                break;
            }
            case 'escape': {
                const cheatSheet = document.getElementById('shortcutModal');
                if (cheatSheet && cheatSheet.classList.contains('is-open')) {
                    closeCheatSheet();
                    event.preventDefault();
                    return;
                }
                const openModal = document.querySelector('.modal.show');
                if (openModal && window.bootstrap) {
                    event.preventDefault();
                    bootstrap.Modal.getOrCreateInstance(openModal).hide();
                } else {
                    const dashboard = document.getElementById('dashboard');
                    if (dashboard && dashboard.classList.contains('nav-open')) {
                        document.getElementById('menuBtn').click();
                    }
                }
                break;
            }
            case 'save': {
                const activeForm = document.activeElement && document.activeElement.closest('form');
                const saveButton = activeForm
                    ? activeForm.querySelector('[data-shortcut="save"]')
                    : findVisible('[data-shortcut="save"]');
                if (saveButton && isVisible(saveButton)) {
                    event.preventDefault();
                    saveButton.click();
                }
                break;
            }
            case 'cheatSheet':
                event.preventDefault();
                toggleCheatSheet();
                break;
            case 'newSale':
                clickIfPresent('[data-shortcut="new-sale"]', event);
                break;
            case 'checkout':
                clickIfPresent('[data-shortcut="checkout"]', event);
                break;
            case 'discount':
                clickIfPresent('[data-shortcut="discount"]', event);
                break;
            case 'holdOrder':
                clickIfPresent('[data-shortcut="hold-order"]', event);
                break;
            case 'voidItem': {
                const focusedLine = document.activeElement && document.activeElement.closest('#posLines li');
                const removeButton = focusedLine && focusedLine.querySelector('[data-shortcut="void-item"]');
                if (removeButton && isVisible(removeButton)) {
                    event.preventDefault();
                    removeButton.click();
                }
                break;
            }
            case 'newRecord':
                clickIfPresent('[data-shortcut="new-record"]', event);
                break;
            case 'exportReport':
                clickIfPresent('[data-shortcut="export-report"]', event);
                break;
        }
    }

    function buildCheatSheet() {
        let modal = document.getElementById('shortcutModal');
        if (modal) {
            const oldRole = modal.dataset.role;
            if (oldRole !== currentRole()) {
                modal.remove();
                modal = null;
            }
        }
        if (modal) {
            return modal;
        }

        const role = currentRole();
        const wrapper = document.createElement('div');
        wrapper.id = 'shortcutModal';
        wrapper.className = 'sc-backdrop';
        wrapper.dataset.role = role;
        wrapper.setAttribute('role', 'dialog');
        wrapper.setAttribute('aria-modal', 'true');
        wrapper.setAttribute('aria-hidden', 'true');
        wrapper.setAttribute('aria-labelledby', 'scTitle');

        const dialog = document.createElement('div');
        dialog.className = 'sc-dialog';
        const header = document.createElement('div');
        header.className = 'sc-header';
        const title = document.createElement('h2');
        title.id = 'scTitle';
        title.className = 'sc-title';
        title.textContent = 'Keyboard Shortcuts (' + role.toUpperCase() + ')';
        const close = document.createElement('button');
        close.type = 'button';
        close.className = 'sc-close';
        close.setAttribute('aria-label', 'Close shortcuts');
        close.title = 'Close (Esc)';
        close.textContent = '×';
        header.append(title, close);

        const table = document.createElement('table');
        table.className = 'sc-table';
        const thead = document.createElement('thead');
        const headRow = document.createElement('tr');
        ['Keystroke', 'Action'].forEach(function (text) {
            const cell = document.createElement('th');
            cell.scope = 'col';
            cell.textContent = text;
            headRow.appendChild(cell);
        });
        thead.appendChild(headRow);
        const tbody = document.createElement('tbody');
        SHORTCUTS.filter(function (shortcut) { return shortcut.roles.includes(role); })
            .forEach(function (shortcut) {
                const row = document.createElement('tr');
                const keyCell = document.createElement('td');
                const key = document.createElement('kbd');
                key.className = 'sc-kbd';
                key.textContent = shortcut.key;
                keyCell.appendChild(key);
                const labelCell = document.createElement('td');
                labelCell.textContent = shortcut.label;
                row.append(keyCell, labelCell);
                tbody.appendChild(row);
            });
        table.append(thead, tbody);

        const note = document.createElement('p');
        note.className = 'sc-note';
        note.textContent = 'Shortcuts pause while typing in text fields, except F1 and Esc. Some actions are available only on the relevant page.';
        dialog.append(header, table, note);
        wrapper.appendChild(dialog);
        document.body.appendChild(wrapper);

        close.addEventListener('click', closeCheatSheet);
        wrapper.addEventListener('click', function (event) {
            if (event.target === wrapper) {
                closeCheatSheet();
            }
        });
        wrapper.addEventListener('keydown', function (event) {
            if (event.key === 'Tab') {
                event.preventDefault();
                close.focus();
            }
        });
        return wrapper;
    }

    let returnFocus = null;
    function toggleCheatSheet() {
        const modal = buildCheatSheet();
        const open = !modal.classList.contains('is-open');
        modal.classList.toggle('is-open', open);
        modal.setAttribute('aria-hidden', String(!open));
        if (open) {
            returnFocus = document.activeElement;
            modal.querySelector('.sc-close').focus();
        } else if (returnFocus && typeof returnFocus.focus === 'function') {
            returnFocus.focus();
        }
    }

    function closeCheatSheet() {
        const modal = document.getElementById('shortcutModal');
        if (modal) {
            modal.classList.remove('is-open');
            modal.setAttribute('aria-hidden', 'true');
        }
        if (returnFocus && typeof returnFocus.focus === 'function') {
            returnFocus.focus();
        }
    }

    document.addEventListener('keydown', function (event) {
        if (!window.USER_ROLE || !document.getElementById('dashboard').classList.contains('active')) {
            return;
        }

        const active = document.activeElement;
        const tag = active ? active.tagName.toLowerCase() : '';
        const isTyping = tag === 'input' || tag === 'textarea' || tag === 'select' || !!(active && active.isContentEditable);
        const role = currentRole();

        if (event.key === 'F1') {
            runAction('help', event);
            return;
        }
        if (event.key === 'Escape') {
            runAction('escape', event);
            return;
        }
        if ((event.ctrlKey || event.metaKey) && event.key.toLowerCase() === 's') {
            runAction('save', event);
            return;
        }
        if (event.altKey && !event.ctrlKey && !event.metaKey && /^[1-9]$/.test(event.key)) {
            clickIfPresent('[data-nav-index="' + event.key + '"]', event);
            return;
        }
        if (event.altKey && !event.ctrlKey && !event.metaKey) {
            const key = event.key.toLowerCase();
            if (role === 'cashier' && key === 'd') return runAction('discount', event);
            if (role === 'cashier' && key === 'h') return runAction('holdOrder', event);
            if (role === 'admin' && key === 'n') return runAction('newRecord', event);
            if (role === 'admin' && key === 'e') return runAction('exportReport', event);
        }
        if (role === 'cashier' && event.key === 'F2') {
            return runAction('newSale', event);
        }
        if (role === 'cashier' && event.key === 'F4') {
            return runAction('checkout', event);
        }
        if (isTyping) {
            return;
        }
        if (event.key === '/') {
            runAction('search', event);
        } else if (event.key === '?') {
            runAction('cheatSheet', event);
        } else if (event.key === 'Delete' && role === 'cashier') {
            runAction('voidItem', event);
        }
    });

    document.getElementById('shortcutTrigger').addEventListener('click', toggleCheatSheet);
    window.openShortcutCheatSheet = toggleCheatSheet;
})();
