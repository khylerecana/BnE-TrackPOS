// Role-specific help content and interactions for the Help view.
const HELP_CONTENT = {
    admin: {
        faqs: [
            { q: 'Who can see each transaction?', a: 'Admins can see store transactions. Cashiers can see only their own sales.' },
            { q: 'How are returned items counted?', a: 'Approved returns are excluded from sales income. A sold line can be returned only once, while its warranty is active.' },
            { q: 'What does the low-stock alert mean?', a: 'An item is low in stock when its quantity is at or below its configured threshold. The default threshold is 10 pieces.' }
        ],
        guides: [
            { title: 'Add or update an inventory item', steps: ['Open Inventory.', 'Choose Add item or open an existing item to edit it.', 'Enter the item details, prices, stock, and warranty, then save.'] },
            { title: 'Review a return request', steps: ['Open Transaction and find the sold item.', 'Open its details and review the return information.', 'Record the staff decision. Approve only when the item meets the warranty and return rules.'] },
            { title: 'Add an employee', steps: ['Open Employee and choose Add employee.', 'Enter the employee details and select Admin or Cashier.', 'Save the account and give the employee their login details securely.'] },
            { title: 'Keyboard shortcuts', steps: ['Press ? to open the shortcuts list.', 'Press the listed keys to perform actions quickly.', 'Some shortcuts may vary by user role.'] }
        ],
        troubleshooting: [
            { issue: 'A transaction or report will not load', fix: 'Check your connection and sign-in session, then retry. If it continues, note the page and error time for your system administrator.' },
            { issue: 'An item cannot be saved', fix: 'Check that required fields are filled in, prices are valid, and the item name and model number are not already in use.' },
            { issue: 'An employee cannot be added as an Admin', fix: 'The system allows at most two Admin accounts. Change an existing Admin role before adding another.' }
        ],
        policies: [
            { title: 'Sales and returns', body: 'Prices, discounts, VAT, payment, and change are verified by the server. Approved returns are not counted as sales.' },
            { title: 'Account access', body: 'Keep account credentials private. Admin-only pages include Employee and Audit; cashiers cannot access them.' },
            { title: 'Audit history', body: 'Important item, employee, and transaction actions are recorded in Audit, including failed attempts.' }
        ]
    },
    cashier: {
        faqs: [
            { q: 'Can I see other cashiers’ transactions?', a: 'No. Cashiers can see their own sales. Admins can see transactions for the whole store.' },
            { q: 'When is the wholesale price used?', a: 'The POS applies the wholesale price when the item’s minimum quantity is reached and that price is lower than retail.' },
            { q: 'How do I give a customer their receipt?', a: 'After checkout, show the receipt QR code to the customer. Scanning it opens the digital receipt.' },
            { q: 'Where are held orders saved?', a: 'Held orders are saved in this browser on this device. They are not shared across browsers or devices.' }
        ],
        guides: [
            { title: 'Complete a sale', steps: ['Open POS and add items to the cart.', 'Check quantities and the displayed prices.', 'Choose Cash or GCash, enter the required payment details, and confirm the sale.', 'Show the customer the receipt or QR code.'] },
            { title: 'Hold and recall an order', steps: ['From POS, choose Hold to save the current cart.', 'Open the held orders list when you are ready to continue.', 'Recall the order and confirm the cart before checkout.'] },
            { title: 'Find a past sale', steps: ['Open Transaction.', 'Search by item, model, cashier, date, total, or receipt number.', 'Open a transaction row to review its details and receipt.'] },
            { title: 'Keyboard shortcuts', steps: ['Press ? to open the shortcuts list.', 'Press the listed keys to perform actions quickly.', 'Some shortcuts may vary by user role.'] }
        ],
        troubleshooting: [
            { issue: 'Checkout is rejected', fix: 'Check that the requested quantity is available and that the payment amount and required GCash reference are valid.' },
            { issue: 'A held order is missing', fix: 'Held orders are stored in the browser that created them. Return to that browser and device, and check that its local browser data has not been cleared.' },
            { issue: 'You cannot open an Admin page', fix: 'Employee and Audit are available to Admin accounts only. Contact an Admin if you need access.' }
        ],
        policies: [
            { title: 'Cash and GCash payments', body: 'Cash sales require the amount received. GCash sales require a reference number. The server verifies payment totals and change.' },
            { title: 'Warranties and returns', body: 'Warranty starts on the purchase date. A return must be checked by staff, submitted while the warranty is active, and can be recorded only once per sold line.' },
            { title: 'Account access', body: 'Keep your login details private. Your Transaction page shows your own sales; Admin pages are restricted.' }
        ]
    }
};

const HELP_LABELS = {
    faqs: 'q',
    guides: 'title',
    troubleshooting: 'issue',
    policies: 'title'
};

const HELP_TITLES = {
    faqs: 'Self-Service FAQs',
    guides: 'How-To Guides',
    troubleshooting: 'Troubleshooting',
    policies: 'Account & Policy Info'
};

let activeHelpTab = 'faqs';
let activeHelpRole = 'cashier';

function makeHelpCard(category, item) {
    const card = document.createElement('article');
    card.className = 'help-card searchable-item';

    const header = document.createElement('button');
    header.type = 'button';
    header.className = 'help-card-header';
    header.setAttribute('aria-expanded', 'false');

    const title = document.createElement('span');
    title.textContent = item[HELP_LABELS[category]];
    const chevron = document.createElement('span');
    chevron.className = 'help-chevron';
    chevron.setAttribute('aria-hidden', 'true');
    chevron.textContent = '▾';
    header.append(title, chevron);

    const body = document.createElement('div');
    body.className = 'help-card-body';
    if (category === 'guides') {
        const steps = document.createElement('ol');
        steps.className = 'help-steps';
        item.steps.forEach(function (step) {
            const li = document.createElement('li');
            li.textContent = step;
            steps.appendChild(li);
        });
        body.appendChild(steps);
    } else {
        if (category === 'troubleshooting') {
            const label = document.createElement('strong');
            label.textContent = 'Resolution: ';
            body.appendChild(label);
            body.append(document.createTextNode(item.fix));
        } else {
            body.textContent = item.a || item.body;
        }
    }

    header.addEventListener('click', function () {
        const isOpen = card.classList.toggle('open');
        header.setAttribute('aria-expanded', String(isOpen));
    });
    card.append(header, body);
    return card;
}

function renderHelpArticles() {
    const content = HELP_CONTENT[activeHelpRole];
    Object.keys(HELP_LABELS).forEach(function (category) {
        const section = document.getElementById('help-' + category);
        section.replaceChildren();
        content[category].forEach(function (item) {
            section.appendChild(makeHelpCard(category, item));
        });
    });
    filterHelpArticles();
}

function setHelpTab(category) {
    activeHelpTab = category;
    document.querySelectorAll('[data-help-tab]').forEach(function (button) {
        const selected = button.dataset.helpTab === category;
        button.classList.toggle('active', selected);
        button.setAttribute('aria-selected', String(selected));
        button.tabIndex = selected ? 0 : -1;
    });
    Object.keys(HELP_LABELS).forEach(function (key) {
        const section = document.getElementById('help-' + key);
        const active = key === category;
        section.hidden = !active;
        section.classList.toggle('active', active);
    });
}

function filterHelpArticles() {
    const query = document.getElementById('helpSearchInput').value.trim().toLocaleLowerCase();
    const sections = Object.keys(HELP_LABELS);
    let matches = 0;

    sections.forEach(function (category) {
        const section = document.getElementById('help-' + category);
        const showSection = query !== '' || category === activeHelpTab;
        section.hidden = !showSection;
        section.classList.toggle('active', showSection);
        section.querySelectorAll('.help-card').forEach(function (card) {
            const match = query === '' || card.textContent.toLocaleLowerCase().includes(query);
            card.hidden = !match;
            if (match) {
                matches++;
            } else {
                card.classList.remove('open');
                card.querySelector('.help-card-header').setAttribute('aria-expanded', 'false');
            }
            if (query !== '' && match) {
                card.classList.add('open');
                card.querySelector('.help-card-header').setAttribute('aria-expanded', 'true');
            }
        });
    });

    document.getElementById('helpEmpty').hidden = matches > 0;
}

function renderHelpCenter(role) {
    activeHelpRole = role === 'Admin' || role === 'admin' ? 'admin' : 'cashier';
    document.getElementById('helpRole').textContent = activeHelpRole + ' Portal';
    document.getElementById('helpTitle').textContent =
        activeHelpRole === 'admin' ? 'Admin Help Center' : 'Cashier Help Center';
    document.getElementById('helpSearchInput').value = '';
    setHelpTab('faqs');
    renderHelpArticles();
}

document.querySelectorAll('[data-help-tab]').forEach(function (button) {
    button.addEventListener('click', function () {
        setHelpTab(button.dataset.helpTab);
        filterHelpArticles();
    });
});

document.getElementById('helpSearchInput').addEventListener('input', filterHelpArticles);
