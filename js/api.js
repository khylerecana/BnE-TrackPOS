// js/api.js
// Every call to the PHP backend is here. app.js calls these small functions.

// "/api" works when the website and the PHP files are on the same server (recommended).
// If your PHP is on another server, write its address, for example: 'https://my-server.com/api'
const API_BASE = '/api';

// If the server says "not logged in" (401) while someone is using the app,
// app.js can set this function to send the user back to the login screen.
let onSessionEnded = null;

// Sends a request and returns the answer. Throws an Error with a readable message if it fails.
async function request(path, method, body) {
    const options = {
        method: method,
        credentials: 'include',            // send the login cookie
        headers: { 'Content-Type': 'application/json' }
    };
    if (body !== undefined) {
        options.body = JSON.stringify(body);
    }

    let response;
    try {
        response = await fetch(API_BASE + '/' + path, options);
    } catch (error) {
        throw new Error('Cannot reach the server. Check your connection.');
    }

    let data;
    try {
        data = await response.json();
    } catch (error) {
        throw new Error('Server error (' + response.status + '). Check the PHP error log.');
    }

    if (!response.ok || data.success === false) {
        if (response.status === 401 && onSessionEnded && path !== 'auth/login.php') {
            onSessionEnded();
        }
        const error = new Error(data.message || 'Request failed (' + response.status + ')');
        error.status = response.status;
        error.code = data.code || ''; //error code from backend - optionap
        throw error;
    }
    return data;
}

const api = {
    // Login / logout
    checkSession: function () {
        return request('auth/login.php', 'GET');
    },
    login: function (id, password, role) {
        return request('auth/login.php', 'POST', { identifier: id, secret: password, role: role });
    },
    logout: function () {
        return request('auth/logout.php', 'POST', {});
    },

    // Dashboard numbers
    getReport: function () {
        return request('reports/index.php', 'GET');
    },

    // Items (inventory)
    getItems: function () {
        return request('items/index.php', 'GET');
    },
    getItemAudits: function (itemId) {
        return request('items/index.php?audits=' + itemId, 'GET');
    },
    addItem: function (form) {
        return request('items/index.php', 'POST', form);
    },
    editItem: function (form) {
        return request('items/index.php', 'PUT', form);
    },
    deleteItem: function (itemId) {
        return request('items/index.php?item_id=' + itemId, 'DELETE');
    },

    // Sales
    checkout: function (cart, method, received, reference) {
        return request('sales/checkout.php', 'POST', {
            items: cart, payment_method: method, amount_received: received, payment_ref: reference
        });
    },
    voidOrder: function (orderNo, count, total) {
        return request('sales/void.php', 'POST', { order_no: orderNo, count: count, total: total });
    },

    // Transactions
    // The transactions API is used for searching, filtering, and paginating sales line items.
    getTransactions: function (page, search) {
        return request('transactions/index.php?page=' + (page || 1) + '&q=' + encodeURIComponent(search || ''), 'GET');
    },
    getOrderLines: function (orderNo) {
        return request('transactions/index.php?order=' + orderNo, 'GET');
    },
    getReceipt: function (token) {
        return request('transactions/index.php?token=' + encodeURIComponent(token), 'GET');
    },
    decideReturn: function (saleItemId, result, reason, restock) {
        return request('transactions/return.php', 'POST', {
            sale_item_id: saleItemId, result: result, reason: reason, restock: restock
        });
    },

    // Employees
    getEmployees: function () {
        return request('employees/index.php', 'GET');
    },
    getSessions: function (employeeId) {
        return request('employees/index.php?sessions=' + employeeId, 'GET');
    },
    addEmployee: function (form) {
        return request('employees/index.php', 'POST', form);
    },
    editEmployee: function (form) {
        return request('employees/index.php', 'PUT', form);
    },

    // Audit
    getAudits: function (module, search) {
        return request('audit/index.php?module=' + encodeURIComponent(module) + '&q=' + encodeURIComponent(search), 'GET');
    },

    // Backup (admin only). Downloads a pg_dump custom-format file.
    downloadBackup: async function () {
        let response;
        try {
            response = await fetch(API_BASE + '/backup/download.php', {
                method: 'POST',
                credentials: 'include',
                headers: { 'Content-Type': 'application/json' },
                body: '{}'
            });
        } catch (error) {
            throw new Error('Cannot reach the server. Check your connection.');
        }

        // Errors come back as JSON; a good backup comes back as a file
        const type = response.headers.get('Content-Type') || '';
        if (!response.ok || type.indexOf('application/json') !== -1) {
            let message = 'Backup failed (' + response.status + ').';
            try {
                const data = await response.json();
                if (data.message) { message = data.message; }
            } catch (error) { /* keep the default message */ }
            if (response.status === 401 && onSessionEnded) { onSessionEnded(); }
            throw new Error(message);
        }

        const blob = await response.blob();
        const now = new Date();
        const pad = function (n) { return String(n).padStart(2, '0'); };
        const stamp = now.getFullYear() + '-' + pad(now.getMonth() + 1) + '-' + pad(now.getDate()) +
                      '_' + pad(now.getHours()) + pad(now.getMinutes()) + pad(now.getSeconds());
        const url = URL.createObjectURL(blob);
        const link = document.createElement('a');
        link.href = url;
        link.download = 'bne_backup_' + stamp + '.dump';
        document.body.appendChild(link);
        link.click();
        link.remove();
        URL.revokeObjectURL(url);
        return true;
    }
};


// "Download backup" button (Audit page). Listens on the whole page,
// so it works even if the button is created or shown later.
document.addEventListener('click', async function (event) {
    const button = event.target.closest('#backupBtn');
    if (!button || button.disabled) {
        return;
    }
    const say = function (text, kind) {
        if (typeof toast === 'function') { toast(text, kind); } else { alert(text); }
    };
    const label = button.textContent;
    button.disabled = true;
    button.textContent = 'Creating backup…';
    say('Creating the backup. Please wait, this can take a minute.', 'info');
    try {
        await api.downloadBackup();
        say('Backup downloaded.');
    } catch (error) {
        say(error.message, true);
    } finally {
        button.disabled = false;
        button.textContent = label;
    }
});