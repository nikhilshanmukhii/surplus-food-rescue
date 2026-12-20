import http from 'node:http';
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { fileURLToPath } from 'node:url';
import { DatabaseSync } from 'node:sqlite';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const ROOT_DIR = path.resolve(__dirname, '..');
const WEB_DIR = path.join(ROOT_DIR, 'web');
const UPLOADS_DIR = path.join(__dirname, 'uploads');
const DB_PATH = path.join(__dirname, 'surplus_food.db');
const PORT = Number(process.env.PORT || 3000);
const HOST = process.env.HOST || '127.0.0.1';
const ADMIN_ACCESS_CODE = process.env.ADMIN_ACCESS_CODE || 'ADMIN-2026';

fs.mkdirSync(UPLOADS_DIR, { recursive: true });

// -----------------------------------------------------------------------------
// Password & token helpers
// -----------------------------------------------------------------------------
function hashPassword(password) {
  const salt = crypto.randomBytes(16).toString('hex');
  const hash = crypto.scryptSync(String(password), salt, 64).toString('hex');
  return `${salt}:${hash}`;
}

function verifyPassword(password, stored) {
  if (!stored || !stored.includes(':')) return false;
  const [salt, keyHex] = stored.split(':');
  const derived = crypto.scryptSync(String(password), salt, 64);
  const storedBuf = Buffer.from(keyHex, 'hex');
  if (derived.length !== storedBuf.length) return false;
  return crypto.timingSafeEqual(derived, storedBuf);
}

function sha256(str) {
  return crypto.createHash('sha256').update(str).digest('hex');
}

function makePickupCode() {
  const year = new Date().getUTCFullYear();
  const hex = crypto.randomBytes(3).toString('hex').slice(0, 5).toUpperCase();
  return `FD-${year}-${hex}`;
}

function makeListingRef() {
  return `LST-${Math.floor(1000 + Math.random() * 9000)}-${crypto.randomBytes(1).toString('hex').toUpperCase()}`;
}

// -----------------------------------------------------------------------------
// SQLite Database Initialization
// -----------------------------------------------------------------------------
const db = new DatabaseSync(DB_PATH);
db.exec(`
  PRAGMA foreign_keys = ON;
  PRAGMA journal_mode = WAL;

  CREATE TABLE IF NOT EXISTS profiles (
    id TEXT PRIMARY KEY,
    full_name TEXT NOT NULL DEFAULT '',
    email TEXT NOT NULL UNIQUE,
    password_hash TEXT NOT NULL,
    phone TEXT,
    org_name TEXT,
    role TEXT NOT NULL DEFAULT 'USER' CHECK (role IN ('USER', 'ADMIN', 'SYSTEM_OWNER')),
    is_suspended INTEGER NOT NULL DEFAULT 0,
    is_deleted INTEGER NOT NULL DEFAULT 0,
    deleted_at TEXT,
    created_at TEXT NOT NULL DEFAULT (datetime('now')),
    updated_at TEXT NOT NULL DEFAULT (datetime('now'))
  );

  CREATE TABLE IF NOT EXISTS sessions (
    token_hash TEXT PRIMARY KEY,
    user_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
    expires_at TEXT NOT NULL,
    created_at TEXT NOT NULL DEFAULT (datetime('now'))
  );

  CREATE TABLE IF NOT EXISTS food_listings (
    id TEXT PRIMARY KEY,
    listing_ref TEXT NOT NULL UNIQUE,
    donor_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
    title TEXT NOT NULL,
    category TEXT NOT NULL DEFAULT 'Meals',
    diet_type TEXT NOT NULL DEFAULT 'VEG' CHECK (diet_type IN ('VEG', 'NON_VEG', 'VEGAN')),
    listing_type TEXT NOT NULL DEFAULT 'FREE_DONATION' CHECK (listing_type IN ('FREE_DONATION', 'DISCOUNTED_DEAL')),
    original_price REAL NOT NULL DEFAULT 0,
    deal_price REAL NOT NULL DEFAULT 0,
    servings_total INTEGER NOT NULL CHECK (servings_total > 0),
    servings_left INTEGER NOT NULL CHECK (servings_left >= 0),
    pickup_location TEXT NOT NULL,
    notes TEXT,
    photo_path TEXT,
    expires_at TEXT NOT NULL,
    status TEXT NOT NULL DEFAULT 'PENDING_APPROVAL'
      CHECK (status IN ('PENDING_APPROVAL', 'ACTIVE', 'CLAIMED_OUT', 'EXPIRED', 'REJECTED', 'DELETED')),
    reject_reason TEXT,
    deleted_at TEXT,
    created_at TEXT NOT NULL DEFAULT (datetime('now')),
    updated_at TEXT NOT NULL DEFAULT (datetime('now'))
  );

  CREATE TABLE IF NOT EXISTS food_reservations (
    id TEXT PRIMARY KEY,
    pickup_code TEXT NOT NULL UNIQUE,
    listing_id TEXT NOT NULL REFERENCES food_listings(id) ON DELETE CASCADE,
    user_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
    servings_reserved INTEGER NOT NULL DEFAULT 1 CHECK (servings_reserved > 0),
    pickup_slot TEXT,
    status TEXT NOT NULL DEFAULT 'RESERVED' CHECK (status IN ('RESERVED', 'PICKED_UP', 'CANCELLED')),
    picked_up_at TEXT,
    created_at TEXT NOT NULL DEFAULT (datetime('now'))
  );

  CREATE TABLE IF NOT EXISTS notifications (
    id TEXT PRIMARY KEY,
    user_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
    title TEXT NOT NULL,
    body TEXT NOT NULL,
    is_read INTEGER NOT NULL DEFAULT 0,
    created_at TEXT NOT NULL DEFAULT (datetime('now'))
  );

  CREATE TABLE IF NOT EXISTS audit_logs (
    id TEXT PRIMARY KEY,
    actor_id TEXT REFERENCES profiles(id) ON DELETE SET NULL,
    action TEXT NOT NULL,
    target_ref TEXT,
    details TEXT,
    created_at TEXT NOT NULL DEFAULT (datetime('now'))
  );

  CREATE TABLE IF NOT EXISTS feedback (
    id TEXT PRIMARY KEY,
    user_id TEXT REFERENCES profiles(id) ON DELETE SET NULL,
    message TEXT NOT NULL,
    rating INTEGER DEFAULT 5,
    created_at TEXT NOT NULL DEFAULT (datetime('now'))
  );
`);

function hoursFromNow(h) {
  return new Date(Date.now() + h * 3600_000).toISOString();
}

function daysAgo(d) {
  return new Date(Date.now() - d * 86400_000).toISOString();
}

function seedDatabase() {
  const existing = db.prepare('SELECT COUNT(*) AS c FROM profiles').get();
  if (existing.c > 0) return;

  const insertProfile = db.prepare(`
    INSERT INTO profiles (id, full_name, email, password_hash, org_name, role, is_suspended, created_at)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?)
  `);

  const users = [
    ['u-student', 'Asha Kumar', 'student@example.com', 'password', 'Hostel Block A', 'USER', 0, daysAgo(18)],
    ['u-admin', 'Ravi Rao', 'admin@example.com', 'password', 'Campus Rescue Desk', 'ADMIN', 0, daysAgo(30)],
    ['u-mess', 'Hostel Block A Mess', 'mess@example.com', 'password', 'Hostel Block A Mess', 'USER', 0, daysAgo(20)],
    ['u-bakery', 'City Bakery', 'bakery@example.com', 'password', 'City Bakery', 'USER', 0, daysAgo(14)],
    ['u-rest', 'Spice Route Kitchen', 'restaurant@example.com', 'password', 'Local restaurant', 'USER', 0, daysAgo(12)],
    ['u-ngo', 'Helping Hands NGO', 'ngo@example.com', 'password', 'Helping Hands NGO', 'USER', 0, daysAgo(16)],
    ['u-vol', 'Student Volunteer', 'volunteer@example.com', 'password', 'Volunteer Circle', 'USER', 1, daysAgo(9)]
  ];

  for (const [id, name, email, pw, org, role, suspended, created] of users) {
    insertProfile.run(id, name, email, hashPassword(pw), org, role, suspended, created);
  }

  const insertListing = db.prepare(`
    INSERT INTO food_listings (
      id, listing_ref, donor_id, title, category, diet_type, listing_type,
      original_price, deal_price, servings_total, servings_left,
      pickup_location, notes, photo_path, expires_at, status, created_at, updated_at
    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
  `);

  const listings = [
    [
      'l-hostel-1', 'LST-1001', 'u-mess', 'Veg meals: rice, dal, sabzi', 'Meals', 'VEG', 'FREE_DONATION',
      0, 0, 25, 25, 'Hostel Block A, main gate · 1.2 km', 'Cooked fresh at 7:30 PM. Please bring clean containers.',
      null, hoursFromNow(3), 'ACTIVE', daysAgo(0), daysAgo(0)
    ],
    [
      'l-rest-1', 'LST-1002', 'u-rest', 'Chapati and paneer curry', 'Meals', 'VEG', 'FREE_DONATION',
      0, 0, 12, 12, 'Local restaurant, back door · 2.4 km', 'Packed hot in foil trays at 9:00 PM.',
      null, hoursFromNow(4), 'ACTIVE', daysAgo(0), daysAgo(0)
    ],
    [
      'l-bakery-1', 'LST-1003', 'u-bakery', 'Bread and buns', 'Bakery', 'VEG', 'DISCOUNTED_DEAL',
      80, 40, 3, 3, 'City Bakery, Station Rd · 0.8 km', 'Baked today at 4:00 PM. 50% off per kg pack.',
      null, hoursFromNow(5), 'ACTIVE', daysAgo(0), daysAgo(0)
    ],
    [
      'l-sweets-1', 'LST-1004', 'u-bakery', 'Mixed sweets box', 'Snacks', 'VEG', 'DISCOUNTED_DEAL',
      100, 70, 4, 4, 'Annapurna Sweet Shop · 1.5 km', 'Freshly packed assorted boxes. Pay on pickup.',
      null, hoursFromNow(6), 'ACTIVE', daysAgo(0), daysAgo(0)
    ],
    [
      'l-combo-1', 'LST-1005', 'u-rest', 'Dinner combo', 'Meals', 'NON_VEG', 'DISCOUNTED_DEAL',
      150, 90, 6, 6, 'Spice Route Kitchen · 2.4 km', 'Complete dinner meal tray ready for pickup.',
      null, hoursFromNow(4.5), 'ACTIVE', daysAgo(0), daysAgo(0)
    ],
    [
      'l-pend-1', 'LST-1006', 'u-mess', 'Idli & sambar breakfast tray', 'Meals', 'VEGAN', 'FREE_DONATION',
      0, 0, 18, 18, 'Hostel Block A, mess counter · 1.2 km', 'Extra morning batch kept warm in thermal vessels.',
      null, hoursFromNow(7), 'PENDING_APPROVAL', daysAgo(0), daysAgo(0)
    ],
    [
      'l-pend-2', 'LST-1007', 'u-bakery', 'Evening samosa & puff tray', 'Snacks', 'VEG', 'FREE_DONATION',
      0, 0, 15, 15, 'City Bakery, Station Rd · 0.8 km', 'Surplus evening snacks sealed in food-grade boxes.',
      null, hoursFromNow(5), 'PENDING_APPROVAL', daysAgo(0), daysAgo(0)
    ],
    [
      'l-pend-3', 'LST-1008', 'u-rest', 'Fresh fruit & veg crate', 'Groceries', 'VEGAN', 'FREE_DONATION',
      0, 0, 10, 10, 'Campus Organic Mart · 0.6 km', 'Slightly bruised produce, perfect for same-day cooking.',
      null, hoursFromNow(8), 'PENDING_APPROVAL', daysAgo(0), daysAgo(0)
    ],
    // Past completed listings for live SQL analytics
    [
      'l-past-1', 'LST-0991', 'u-mess', 'South Indian lunch meals', 'Meals', 'VEG', 'FREE_DONATION',
      0, 0, 40, 0, 'Hostel Block A, main gate', 'Delivered to NGO van.',
      null, daysAgo(1), 'CLAIMED_OUT', daysAgo(1), daysAgo(1)
    ],
    [
      'l-past-2', 'LST-0992', 'u-bakery', 'Whole wheat loaves', 'Bakery', 'VEGAN', 'DISCOUNTED_DEAL',
      60, 30, 16, 0, 'City Bakery, Station Rd', 'All packs rescued.',
      null, daysAgo(2), 'CLAIMED_OUT', daysAgo(2), daysAgo(2)
    ],
    [
      'l-past-3', 'LST-0993', 'u-rest', 'Vegetable pulao boxes', 'Meals', 'VEG', 'FREE_DONATION',
      0, 0, 22, 0, 'Spice Route Kitchen', 'Picked up on time.',
      null, daysAgo(3), 'CLAIMED_OUT', daysAgo(3), daysAgo(3)
    ],
    [
      'l-past-4', 'LST-0994', 'u-mess', 'Roti & mixed dal trays', 'Meals', 'VEG', 'FREE_DONATION',
      0, 0, 30, 0, 'Hostel Block A, main gate', 'Collected by volunteers.',
      null, daysAgo(4), 'CLAIMED_OUT', daysAgo(4), daysAgo(4)
    ]
  ];

  for (const row of listings) insertListing.run(...row);

  const insertRes = db.prepare(`
    INSERT INTO food_reservations (id, pickup_code, listing_id, user_id, servings_reserved, status, picked_up_at, created_at)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?)
  `);

  insertRes.run('r-hist-1', 'FD-2026-4821A', 'l-past-1', 'u-ngo', 25, 'PICKED_UP', daysAgo(1), daysAgo(1));
  insertRes.run('r-hist-2', 'FD-2026-4822B', 'l-past-1', 'u-student', 15, 'PICKED_UP', daysAgo(1), daysAgo(1));
  insertRes.run('r-hist-3', 'FD-2026-7305C', 'l-past-2', 'u-student', 16, 'PICKED_UP', daysAgo(2), daysAgo(2));
  insertRes.run('r-hist-4', 'FD-2026-6110D', 'l-past-3', 'u-ngo', 22, 'PICKED_UP', daysAgo(3), daysAgo(3));
  insertRes.run('r-hist-5', 'FD-2026-5902E', 'l-past-4', 'u-ngo', 30, 'PICKED_UP', daysAgo(4), daysAgo(4));

  const insertNotif = db.prepare(`
    INSERT INTO notifications (id, user_id, title, body, is_read, created_at) VALUES (?, ?, ?, ?, ?, ?)
  `);
  insertNotif.run('n-1', 'u-student', 'Fresh meals nearby', 'Hostel Block A shared 25 free veg meals ready for pickup.', 0, daysAgo(0));
  insertNotif.run('n-2', 'u-student', '50% off Bakery Deal', 'City Bakery listed Bread and buns at ₹40 (was ₹80).', 0, daysAgo(0));
  insertNotif.run('n-3', 'u-admin', '3 pending donations', 'Idli tray, Samosa tray, and Fresh produce crate await approval.', 0, daysAgo(0));

  db.prepare(`
    INSERT INTO audit_logs (id, actor_id, action, target_ref, details, created_at)
    VALUES (?, ?, ?, ?, ?, ?)
  `).run('a-1', 'u-admin', 'SYSTEM_SEEDED', 'DB', 'Initialized SQLite database with starter records.', daysAgo(0));
}

seedDatabase();

// -----------------------------------------------------------------------------
// Helper utilities
// -----------------------------------------------------------------------------
const MIME_TYPES = {
  '.html': 'text/html; charset=utf-8',
  '.js': 'text/javascript; charset=utf-8',
  '.mjs': 'text/javascript; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.json': 'application/json; charset=utf-8',
  '.webmanifest': 'application/manifest+json; charset=utf-8',
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.jpeg': 'image/jpeg',
  '.webp': 'image/webp',
  '.svg': 'image/svg+xml',
  '.ico': 'image/x-icon'
};

function sendJson(res, status, data) {
  const payload = JSON.stringify(data);
  res.writeHead(status, {
    'Content-Type': 'application/json; charset=utf-8',
    'Cache-Control': 'no-store'
  });
  res.end(payload);
}

function readBody(req, maxBytes = 8 * 1024 * 1024) {
  return new Promise((resolve, reject) => {
    const chunks = [];
    let total = 0;
    req.on('data', (chunk) => {
      total += chunk.length;
      if (total > maxBytes) {
        reject(new Error('Request payload too large.'));
        req.destroy();
        return;
      }
      chunks.push(chunk);
    });
    req.on('end', () => {
      if (!chunks.length) return resolve({});
      try {
        resolve(JSON.parse(Buffer.concat(chunks).toString('utf8')));
      } catch {
        reject(new Error('Invalid JSON payload.'));
      }
    });
    req.on('error', reject);
  });
}

function publicProfile(row) {
  if (!row) return null;
  return {
    id: row.id,
    full_name: row.full_name,
    email: row.email,
    phone: row.phone,
    org_name: row.org_name,
    role: row.role,
    is_suspended: Boolean(row.is_suspended),
    is_deleted: Boolean(row.is_deleted),
    created_at: row.created_at
  };
}

function getAuthUser(req) {
  const authHeader = req.headers.authorization || '';
  const match = authHeader.match(/^Bearer\s+(.+)$/i);
  if (!match) return null;
  const tokenHash = sha256(match[1].trim());
  const row = db.prepare(`
    SELECT p.* FROM sessions s
    JOIN profiles p ON p.id = s.user_id
    WHERE s.token_hash = ? AND s.expires_at > ? AND p.is_deleted = 0
  `).get(tokenHash, new Date().toISOString());
  return row || null;
}

function isAdmin(user) {
  return user && (user.role === 'ADMIN' || user.role === 'SYSTEM_OWNER') && !user.is_suspended;
}

function createSession(userId) {
  const rawToken = crypto.randomBytes(32).toString('hex');
  const tokenHash = sha256(rawToken);
  const expiresAt = new Date(Date.now() + 30 * 86400_000).toISOString();
  db.prepare('INSERT INTO sessions (token_hash, user_id, expires_at) VALUES (?, ?, ?)').run(tokenHash, userId, expiresAt);
  return rawToken;
}

function savePhotoDataUrl(dataUrl) {
  if (!dataUrl || typeof dataUrl !== 'string') return null;
  const m = dataUrl.match(/^data:(image\/(?:jpeg|png|webp));base64,([A-Za-z0-9+/=]+)$/);
  if (!m) throw new Error('Photo must be JPEG, PNG, or WebP.');
  const mime = m[1];
  const buf = Buffer.from(m[2], 'base64');
  if (buf.length > 5 * 1024 * 1024) throw new Error('Photo exceeds 5 MB limit.');
  const ext = mime === 'image/png' ? 'png' : mime === 'image/webp' ? 'webp' : 'jpg';
  const fileName = `${crypto.randomUUID()}.${ext}`;
  fs.writeFileSync(path.join(UPLOADS_DIR, fileName), buf);
  return `/uploads/${fileName}`;
}

function csvCell(val) {
  const str = String(val ?? '');
  if (/[",\n\r]/.test(str)) return `"${str.replace(/"/g, '""')}"`;
  return str;
}

function mapListingRow(row) {
  return {
    ...row,
    donor_name: row.donor_name || 'Community Donor',
    donor_org: row.donor_org || row.donor_name || 'Community Donor',
    original_price: Number(row.original_price || 0),
    deal_price: Number(row.deal_price || 0),
    servings_total: Number(row.servings_total || 0),
    servings_left: Number(row.servings_left || 0)
  };
}

function getImpactStats(userId = null) {
  const globalTotals = db.prepare(`
    SELECT
      COALESCE(SUM(CASE WHEN status IN ('RESERVED','PICKED_UP') THEN servings_reserved ELSE 0 END), 0) AS meals_served,
      COUNT(DISTINCT CASE WHEN status IN ('RESERVED','PICKED_UP') THEN user_id END) AS active_receivers
    FROM food_reservations
  `).get();

  const activeDonors = db.prepare(`
    SELECT COUNT(DISTINCT donor_id) AS c FROM food_listings WHERE status IN ('ACTIVE', 'CLAIMED_OUT')
  `).get().c;

  const userMeals = userId
    ? db.prepare(`
        SELECT COALESCE(SUM(servings_reserved), 0) AS c
        FROM food_reservations
        WHERE user_id = ? AND status IN ('RESERVED', 'PICKED_UP')
      `).get(userId).c
    : 0;

  // Build 7-day bar series ending today
  const labels = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
  const weekly = [];
  for (let i = 6; i >= 0; i--) {
    const dayDate = new Date(Date.now() - i * 86400_000);
    const isoDay = dayDate.toISOString().slice(0, 10);
    const row = db.prepare(`
      SELECT COALESCE(SUM(servings_reserved), 0) AS meals
      FROM food_reservations
      WHERE substr(created_at, 1, 10) = ? AND status IN ('RESERVED', 'PICKED_UP')
    `).get(isoDay);
    weekly.push({ day: labels[dayDate.getUTCDay()].slice(0, 1), fullDay: labels[dayDate.getUTCDay()], date: isoDay, meals: Number(row.meals || 0) });
  }

  const recentPickups = db.prepare(`
    SELECT r.id, r.pickup_code, r.servings_reserved, r.status, r.created_at,
           l.title, l.pickup_location, l.category,
           COALESCE(p.org_name, p.full_name) AS donor_org
    FROM food_reservations r
    JOIN food_listings l ON l.id = r.listing_id
    JOIN profiles p ON p.id = l.donor_id
    WHERE r.status IN ('RESERVED', 'PICKED_UP')
    ORDER BY r.created_at DESC
    LIMIT 6
  `).all();

  const meals = Number(globalTotals.meals_served || 0);
  const kgSaved = Number((meals * 0.4).toFixed(1));
  const co2Avoided = Number((kgSaved * 2.5).toFixed(1));

  return {
    meals_served: meals,
    my_meals: Number(userMeals || 0),
    kg_saved: kgSaved,
    co2_avoided: co2Avoided,
    active_donors: Number(activeDonors || 0),
    weekly,
    recent_pickups: recentPickups
  };
}

// -----------------------------------------------------------------------------
// HTTP Router
// -----------------------------------------------------------------------------
const server = http.createServer(async (req, res) => {
  try {
    const reqUrl = new URL(req.url || '/', `http://${req.headers.host || '127.0.0.1'}`);
    const pathname = reqUrl.pathname;
    const method = req.method || 'GET';

    // Serve uploaded images safely
    if (method === 'GET' && pathname.startsWith('/uploads/')) {
      const safeName = path.basename(pathname);
      const filePath = path.join(UPLOADS_DIR, safeName);
      if (!filePath.startsWith(UPLOADS_DIR) || !fs.existsSync(filePath)) {
        res.writeHead(404);
        return res.end('Not found');
      }
      const ext = path.extname(filePath).toLowerCase();
      res.writeHead(200, { 'Content-Type': MIME_TYPES[ext] || 'application/octet-stream' });
      return fs.createReadStream(filePath).pipe(res);
    }

    // API routes
    if (pathname.startsWith('/api/')) {
      if (method === 'GET' && pathname === '/api/health') {
        return sendJson(res, 200, { ok: true, engine: 'sqlite', db: 'server/surplus_food.db' });
      }

      if (method === 'POST' && pathname === '/api/auth/signup') {
        const body = await readBody(req);
        const fullName = String(body.full_name || '').trim();
        const email = String(body.email || '').trim().toLowerCase();
        const orgName = String(body.org_name || '').trim();
        const password = String(body.password || '');
        const wantAdmin = Boolean(body.want_admin);
        const accessCode = String(body.access_code || '').trim();

        if (!fullName || fullName.length < 2) return sendJson(res, 400, { error: 'Full name is required.' });
        if (!email || !email.includes('@')) return sendJson(res, 400, { error: 'Valid email is required.' });
        if (password.length < 6) return sendJson(res, 400, { error: 'Password must be at least 6 characters.' });

        const dup = db.prepare('SELECT id FROM profiles WHERE email = ?').get(email);
        if (dup) return sendJson(res, 409, { error: 'An account with this email already exists.' });

        let role = 'USER';
        if (wantAdmin) {
          if (accessCode !== ADMIN_ACCESS_CODE) {
            return sendJson(res, 403, { error: 'Invalid admin access code.' });
          }
          role = 'ADMIN';
        }

        const id = crypto.randomUUID();
        db.prepare(`
          INSERT INTO profiles (id, full_name, email, password_hash, org_name, role)
          VALUES (?, ?, ?, ?, ?, ?)
        `).run(id, fullName, email, hashPassword(password), orgName || fullName, role);

        db.prepare('INSERT INTO notifications (id, user_id, title, body) VALUES (?, ?, ?, ?)')
          .run(crypto.randomUUID(), id, 'Welcome to Surplus Food Rescue', 'Browse nearby meals or post surplus food in 10 seconds.');

        const token = createSession(id);
        const profile = db.prepare('SELECT * FROM profiles WHERE id = ?').get(id);
        return sendJson(res, 201, { token, user: publicProfile(profile) });
      }

      if (method === 'POST' && pathname === '/api/auth/login') {
        const body = await readBody(req);
        const email = String(body.email || '').trim().toLowerCase();
        const password = String(body.password || '');
        const user = db.prepare('SELECT * FROM profiles WHERE email = ? AND is_deleted = 0').get(email);
        if (!user || !verifyPassword(password, user.password_hash)) {
          return sendJson(res, 401, { error: 'Invalid email or password.' });
        }
        const token = createSession(user.id);
        return sendJson(res, 200, { token, user: publicProfile(user) });
      }

      if (method === 'POST' && pathname === '/api/auth/logout') {
        const authHeader = req.headers.authorization || '';
        const match = authHeader.match(/^Bearer\s+(.+)$/i);
        if (match) {
          db.prepare('DELETE FROM sessions WHERE token_hash = ?').run(sha256(match[1].trim()));
        }
        return sendJson(res, 200, { ok: true });
      }

      // Authenticated routes
      const user = getAuthUser(req);
      if (!user) return sendJson(res, 401, { error: 'Authentication required.' });

      if (method === 'GET' && pathname === '/api/auth/me') {
        const unread = db.prepare('SELECT COUNT(*) AS c FROM notifications WHERE user_id = ? AND is_read = 0').get(user.id).c;
        return sendJson(res, 200, { user: publicProfile(user), unread_count: Number(unread) });
      }

      if (method === 'GET' && pathname === '/api/listings') {
        const rows = isAdmin(user)
          ? db.prepare(`
              SELECT l.*, p.full_name AS donor_name, p.org_name AS donor_org
              FROM food_listings l JOIN profiles p ON p.id = l.donor_id
              WHERE l.status IN ('ACTIVE', 'CLAIMED_OUT') OR l.donor_id = ?
              ORDER BY l.created_at DESC
            `).all(user.id)
          : db.prepare(`
              SELECT l.*, p.full_name AS donor_name, p.org_name AS donor_org
              FROM food_listings l JOIN profiles p ON p.id = l.donor_id
              WHERE l.status IN ('ACTIVE', 'CLAIMED_OUT') OR l.donor_id = ?
              ORDER BY l.created_at DESC
            `).all(user.id);
        return sendJson(res, 200, { listings: rows.map(mapListingRow) });
      }

      if (method === 'GET' && /^\/api\/listings\/[^/]+$/.test(pathname)) {
        const id = decodeURIComponent(pathname.split('/')[3]);
        const row = db.prepare(`
          SELECT l.*, p.full_name AS donor_name, p.org_name AS donor_org
          FROM food_listings l JOIN profiles p ON p.id = l.donor_id
          WHERE l.id = ?
        `).get(id);
        if (!row) return sendJson(res, 404, { error: 'Listing not found.' });
        if (!['ACTIVE', 'CLAIMED_OUT'].includes(row.status) && row.donor_id !== user.id && !isAdmin(user)) {
          return sendJson(res, 403, { error: 'Listing not visible.' });
        }
        return sendJson(res, 200, { listing: mapListingRow(row) });
      }

      if (method === 'POST' && pathname === '/api/listings') {
        if (user.is_suspended) return sendJson(res, 403, { error: 'Your account is suspended.' });
        const body = await readBody(req);
        const title = String(body.title || '').trim();
        const category = String(body.category || 'Meals').trim().slice(0, 40);
        const dietType = ['VEG', 'NON_VEG', 'VEGAN'].includes(body.diet_type) ? body.diet_type : 'VEG';
        const listingType = body.listing_type === 'DISCOUNTED_DEAL' ? 'DISCOUNTED_DEAL' : 'FREE_DONATION';
        const originalPrice = listingType === 'DISCOUNTED_DEAL' ? Math.max(0, Number(body.original_price || 0)) : 0;
        const dealPrice = listingType === 'DISCOUNTED_DEAL' ? Math.max(0, Number(body.deal_price || 0)) : 0;
        const servings = Math.max(1, Math.min(500, Math.floor(Number(body.servings_total || 1))));
        const location = String(body.pickup_location || '').trim();
        const notes = String(body.notes || '').trim().slice(0, 500);
        const expiresAtRaw = body.expires_at ? new Date(body.expires_at) : new Date(Date.now() + 2 * 3600_000);

        if (title.length < 3) return sendJson(res, 400, { error: 'Please enter a food title (at least 3 characters).' });
        if (!location) return sendJson(res, 400, { error: 'Pickup location is required.' });
        if (Number.isNaN(expiresAtRaw.getTime()) || expiresAtRaw <= new Date()) {
          return sendJson(res, 400, { error: 'Pickup window must be in the future.' });
        }

        const count24h = db.prepare(`
          SELECT COUNT(*) AS c FROM food_listings
          WHERE donor_id = ? AND created_at > ? AND status <> 'DELETED'
        `).get(user.id, new Date(Date.now() - 86400_000).toISOString()).c;
        if (count24h >= 10) {
          return sendJson(res, 429, { error: 'Daily listing limit reached (max 10 surplus posts per 24 hours).' });
        }

        let photoPath = null;
        if (body.photo_data_url) {
          try {
            photoPath = savePhotoDataUrl(body.photo_data_url);
          } catch (err) {
            return sendJson(res, 400, { error: err.message });
          }
        }

        const id = crypto.randomUUID();
        const listingRef = makeListingRef();
        const initialStatus = isAdmin(user) ? 'ACTIVE' : 'PENDING_APPROVAL';

        db.prepare(`
          INSERT INTO food_listings (
            id, listing_ref, donor_id, title, category, diet_type, listing_type,
            original_price, deal_price, servings_total, servings_left,
            pickup_location, notes, photo_path, expires_at, status
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        `).run(
          id, listingRef, user.id, title, category, dietType, listingType,
          originalPrice, dealPrice, servings, servings,
          location, notes, photoPath, expiresAtRaw.toISOString(), initialStatus
        );

        // Notify admins if pending approval
        if (initialStatus === 'PENDING_APPROVAL') {
          const admins = db.prepare("SELECT id FROM profiles WHERE role IN ('ADMIN','SYSTEM_OWNER') AND is_deleted = 0").all();
          const insNotif = db.prepare('INSERT INTO notifications (id, user_id, title, body) VALUES (?, ?, ?, ?)');
          for (const a of admins) {
            insNotif.run(crypto.randomUUID(), a.id, 'New donation pending', `${title} (${servings} servings) by ${user.org_name || user.full_name}.`);
          }
        }

        db.prepare('INSERT INTO audit_logs (id, actor_id, action, target_ref, details) VALUES (?, ?, ?, ?, ?)')
          .run(crypto.randomUUID(), user.id, 'LISTING_CREATED', listingRef, `${title} · ${initialStatus}`);

        const created = db.prepare(`
          SELECT l.*, p.full_name AS donor_name, p.org_name AS donor_org
          FROM food_listings l JOIN profiles p ON p.id = l.donor_id WHERE l.id = ?
        `).get(id);
        return sendJson(res, 201, { listing: mapListingRow(created) });
      }

      if (method === 'GET' && pathname === '/api/reservations') {
        const rows = db.prepare(`
          SELECT r.*, l.title, l.category, l.diet_type, l.listing_type, l.deal_price,
                 l.pickup_location, l.expires_at, l.photo_path,
                 COALESCE(p.org_name, p.full_name) AS donor_org
          FROM food_reservations r
          JOIN food_listings l ON l.id = r.listing_id
          JOIN profiles p ON p.id = l.donor_id
          WHERE r.user_id = ?
          ORDER BY r.created_at DESC
        `).all(user.id);
        return sendJson(res, 200, { reservations: rows });
      }

      if (method === 'POST' && pathname === '/api/reservations') {
        if (user.is_suspended) return sendJson(res, 403, { error: 'Your account is suspended.' });
        const body = await readBody(req);
        const listingId = String(body.listing_id || '');
        const servings = Math.floor(Number(body.servings || 1));
        const pickupSlot = body.pickup_slot ? String(body.pickup_slot).trim().slice(0, 80) : null;

        if (!listingId) return sendJson(res, 400, { error: 'listing_id is required.' });
        if (servings < 1 || servings > 10) return sendJson(res, 400, { error: 'Reserve between 1 and 10 servings.' });

        db.exec('BEGIN IMMEDIATE');
        try {
          const activeCount = db.prepare("SELECT COUNT(*) AS c FROM food_reservations WHERE user_id = ? AND status = 'RESERVED'").get(user.id).c;
          if (activeCount >= 5) {
            db.exec('ROLLBACK');
            return sendJson(res, 409, { error: 'Maximum 5 active pickups allowed at once.' });
          }

          const listing = db.prepare('SELECT * FROM food_listings WHERE id = ?').get(listingId);
          if (!listing) {
            db.exec('ROLLBACK');
            return sendJson(res, 404, { error: 'Food listing not found.' });
          }
          if (listing.status !== 'ACTIVE' || new Date(listing.expires_at) <= new Date()) {
            db.exec('ROLLBACK');
            return sendJson(res, 409, { error: 'This food listing is no longer available.' });
          }
          if (listing.servings_left < servings) {
            db.exec('ROLLBACK');
            return sendJson(res, 409, { error: `Only ${listing.servings_left} serving(s) remaining.` });
          }

          const remaining = listing.servings_left - servings;
          const nextStatus = remaining === 0 ? 'CLAIMED_OUT' : 'ACTIVE';
          db.prepare("UPDATE food_listings SET servings_left = ?, status = ?, updated_at = datetime('now') WHERE id = ?")
            .run(remaining, nextStatus, listingId);

          const resId = crypto.randomUUID();
          const pickupCode = makePickupCode();
          db.prepare(`
            INSERT INTO food_reservations (id, pickup_code, listing_id, user_id, servings_reserved, pickup_slot, status)
            VALUES (?, ?, ?, ?, ?, ?, 'RESERVED')
          `).run(resId, pickupCode, listingId, user.id, servings, pickupSlot);

          db.prepare('INSERT INTO notifications (id, user_id, title, body) VALUES (?, ?, ?, ?)')
            .run(
              crypto.randomUUID(),
              user.id,
              `Pickup code ${pickupCode}`,
              `Reserved ${servings} serving(s) of ${listing.title}${pickupSlot ? ' · ' + pickupSlot : ''} at ${listing.pickup_location}.`
            );

          if (listing.donor_id !== user.id) {
            db.prepare('INSERT INTO notifications (id, user_id, title, body) VALUES (?, ?, ?, ?)')
              .run(crypto.randomUUID(), listing.donor_id, 'New claim on your listing', `${servings} serving(s) of ${listing.title} reserved (${pickupCode}).`);
          }

          db.prepare('INSERT INTO audit_logs (id, actor_id, action, target_ref, details) VALUES (?, ?, ?, ?, ?)')
            .run(crypto.randomUUID(), user.id, 'RESERVE_FOOD', listing.listing_ref, `Code ${pickupCode} · qty ${servings}`);

          db.exec('COMMIT');

          const saved = db.prepare(`
            SELECT r.*, l.title, l.category, l.diet_type, l.listing_type, l.deal_price,
                   l.pickup_location, l.expires_at, l.photo_path,
                   COALESCE(p.org_name, p.full_name) AS donor_org
            FROM food_reservations r
            JOIN food_listings l ON l.id = r.listing_id
            JOIN profiles p ON p.id = l.donor_id
            WHERE r.id = ?
          `).get(resId);
          return sendJson(res, 201, { reservation: saved });
        } catch (err) {
          db.exec('ROLLBACK');
          throw err;
        }
      }

      if (method === 'POST' && /^\/api\/reservations\/[^/]+\/collect$/.test(pathname)) {
        const id = decodeURIComponent(pathname.split('/')[3]);
        const row = db.prepare(`
          SELECT r.*, l.donor_id FROM food_reservations r JOIN food_listings l ON l.id = r.listing_id WHERE r.id = ?
        `).get(id);
        if (!row) return sendJson(res, 404, { error: 'Reservation not found.' });
        if (row.user_id !== user.id && row.donor_id !== user.id && !isAdmin(user)) {
          return sendJson(res, 403, { error: 'Not authorized.' });
        }
        db.prepare("UPDATE food_reservations SET status = 'PICKED_UP', picked_up_at = datetime('now') WHERE id = ?").run(id);
        db.prepare('INSERT INTO audit_logs (id, actor_id, action, target_ref, details) VALUES (?, ?, ?, ?, ?)')
          .run(crypto.randomUUID(), user.id, 'MARK_COLLECTED', row.pickup_code, `Collected ${row.servings_reserved} serving(s)`);
        const updated = db.prepare('SELECT * FROM food_reservations WHERE id = ?').get(id);
        return sendJson(res, 200, { reservation: updated });
      }

      if (method === 'POST' && /^\/api\/reservations\/[^/]+\/cancel$/.test(pathname)) {
        const id = decodeURIComponent(pathname.split('/')[3]);
        db.exec('BEGIN IMMEDIATE');
        try {
          const row = db.prepare('SELECT * FROM food_reservations WHERE id = ?').get(id);
          if (!row) {
            db.exec('ROLLBACK');
            return sendJson(res, 404, { error: 'Reservation not found.' });
          }
          if (row.user_id !== user.id && !isAdmin(user)) {
            db.exec('ROLLBACK');
            return sendJson(res, 403, { error: 'Not authorized.' });
          }
          if (row.status !== 'RESERVED') {
            db.exec('ROLLBACK');
            return sendJson(res, 409, { error: 'Only active reservations can be cancelled.' });
          }
          db.prepare("UPDATE food_reservations SET status = 'CANCELLED' WHERE id = ?").run(id);
          db.prepare(`
            UPDATE food_listings
            SET servings_left = servings_left + ?,
                status = CASE WHEN status = 'CLAIMED_OUT' THEN 'ACTIVE' ELSE status END,
                updated_at = datetime('now')
            WHERE id = ?
          `).run(row.servings_reserved, row.listing_id);
          db.prepare('INSERT INTO audit_logs (id, actor_id, action, target_ref, details) VALUES (?, ?, ?, ?, ?)')
            .run(crypto.randomUUID(), user.id, 'CANCEL_RESERVATION', row.pickup_code, 'Restored servings');
          db.exec('COMMIT');
          return sendJson(res, 200, { ok: true });
        } catch (err) {
          db.exec('ROLLBACK');
          throw err;
        }
      }

      if (method === 'GET' && pathname === '/api/impact') {
        return sendJson(res, 200, getImpactStats(user.id));
      }

      if (method === 'GET' && pathname === '/api/notifications') {
        const items = db.prepare('SELECT * FROM notifications WHERE user_id = ? ORDER BY created_at DESC LIMIT 30').all(user.id);
        return sendJson(res, 200, { notifications: items.map((n) => ({ ...n, is_read: Boolean(n.is_read) })) });
      }

      if (method === 'POST' && pathname === '/api/notifications/read-all') {
        db.prepare('UPDATE notifications SET is_read = 1 WHERE user_id = ?').run(user.id);
        return sendJson(res, 200, { ok: true });
      }

      if (method === 'POST' && pathname === '/api/feedback') {
        const body = await readBody(req);
        const msg = String(body.message || '').trim().slice(0, 1000);
        const rating = Math.max(1, Math.min(5, Math.floor(Number(body.rating || 5))));
        if (msg.length < 3) return sendJson(res, 400, { error: 'Please write a short feedback message.' });
        db.prepare('INSERT INTO feedback (id, user_id, message, rating) VALUES (?, ?, ?, ?)')
          .run(crypto.randomUUID(), user.id, msg, rating);
        return sendJson(res, 201, { ok: true });
      }

      // Admin endpoints
      if (pathname.startsWith('/api/admin/')) {
        if (!isAdmin(user)) return sendJson(res, 403, { error: 'Admin access required.' });

        if (method === 'GET' && pathname === '/api/admin/overview') {
          const pending = db.prepare("SELECT COUNT(*) AS c FROM food_listings WHERE status = 'PENDING_APPROVAL'").get().c;
          const active = db.prepare("SELECT COUNT(*) AS c FROM food_listings WHERE status = 'ACTIVE'").get().c;
          const livePickups = db.prepare("SELECT COUNT(*) AS c FROM food_reservations WHERE status = 'RESERVED'").get().c;
          const completed = db.prepare("SELECT COUNT(*) AS c FROM food_reservations WHERE status = 'PICKED_UP'").get().c;
          const actionQueue = db.prepare(`
            SELECT l.*, p.full_name AS donor_name, p.org_name AS donor_org
            FROM food_listings l JOIN profiles p ON p.id = l.donor_id
            WHERE l.status = 'PENDING_APPROVAL'
            ORDER BY l.created_at DESC LIMIT 8
          `).all();
          return sendJson(res, 200, {
            kpis: {
              pending_donations: Number(pending),
              active_listings: Number(active),
              live_pickups: Number(livePickups),
              completed_rescues: Number(completed)
            },
            action_queue: actionQueue.map(mapListingRow)
          });
        }

        if (method === 'GET' && pathname === '/api/admin/users') {
          const rows = db.prepare(`
            SELECT p.id, p.full_name, p.email, p.org_name, p.role, p.is_suspended, p.is_deleted, p.created_at,
                   (SELECT COUNT(*) FROM food_listings l WHERE l.donor_id = p.id) AS donations_count,
                   (SELECT COUNT(*) FROM food_reservations r WHERE r.user_id = p.id) AS pickups_count
            FROM profiles p
            ORDER BY p.is_deleted ASC, p.created_at DESC
          `).all();
          return sendJson(res, 200, {
            users: rows.map((r) => ({ ...r, is_suspended: Boolean(r.is_suspended), is_deleted: Boolean(r.is_deleted) }))
          });
        }

        if (method === 'POST' && /^\/api\/admin\/users\/[^/]+\/suspend$/.test(pathname)) {
          const targetId = decodeURIComponent(pathname.split('/')[4]);
          const body = await readBody(req);
          if (targetId === user.id) return sendJson(res, 400, { error: 'You cannot block your own account.' });
          const suspended = body.is_suspended ? 1 : 0;
          db.prepare("UPDATE profiles SET is_suspended = ?, updated_at = datetime('now') WHERE id = ?").run(suspended, targetId);
          const updated = db.prepare('SELECT * FROM profiles WHERE id = ?').get(targetId);
          if (!updated) return sendJson(res, 404, { error: 'User not found.' });
          db.prepare('INSERT INTO audit_logs (id, actor_id, action, target_ref, details) VALUES (?, ?, ?, ?, ?)')
            .run(crypto.randomUUID(), user.id, suspended ? 'USER_BLOCKED' : 'USER_UNBLOCKED', updated.email, 'Updated by admin');
          return sendJson(res, 200, { user: publicProfile(updated) });
        }

        if (method === 'POST' && /^\/api\/admin\/users\/[^/]+\/delete$/.test(pathname)) {
          const targetId = decodeURIComponent(pathname.split('/')[4]);
          const body = await readBody(req);
          if (targetId === user.id) return sendJson(res, 400, { error: 'You cannot remove your own account.' });
          const del = body.is_deleted ? 1 : 0;
          db.prepare("UPDATE profiles SET is_deleted = ?, deleted_at = ?, updated_at = datetime('now') WHERE id = ?")
            .run(del, del ? new Date().toISOString() : null, targetId);
          if (del) db.prepare('DELETE FROM sessions WHERE user_id = ?').run(targetId);
          const updated = db.prepare('SELECT * FROM profiles WHERE id = ?').get(targetId);
          if (!updated) return sendJson(res, 404, { error: 'User not found.' });
          db.prepare('INSERT INTO audit_logs (id, actor_id, action, target_ref, details) VALUES (?, ?, ?, ?, ?)')
            .run(crypto.randomUUID(), user.id, del ? 'USER_REMOVED' : 'USER_RESTORED', updated.email, 'Soft-delete toggle');
          return sendJson(res, 200, { user: publicProfile(updated) });
        }

        if (method === 'GET' && pathname === '/api/admin/listings') {
          const rows = db.prepare(`
            SELECT l.*, p.full_name AS donor_name, p.org_name AS donor_org
            FROM food_listings l JOIN profiles p ON p.id = l.donor_id
            ORDER BY
              CASE l.status WHEN 'PENDING_APPROVAL' THEN 0 WHEN 'ACTIVE' THEN 1 ELSE 2 END,
              l.created_at DESC
          `).all();
          return sendJson(res, 200, { listings: rows.map(mapListingRow) });
        }

        if (method === 'POST' && /^\/api\/admin\/listings\/[^/]+\/status$/.test(pathname)) {
          const id = decodeURIComponent(pathname.split('/')[4]);
          const body = await readBody(req);
          const status = String(body.status || '');
          const reason = body.reason ? String(body.reason).trim().slice(0, 200) : null;
          if (!['PENDING_APPROVAL', 'ACTIVE', 'REJECTED', 'DELETED'].includes(status)) {
            return sendJson(res, 400, { error: 'Invalid status.' });
          }
          const existing = db.prepare('SELECT * FROM food_listings WHERE id = ?').get(id);
          if (!existing) return sendJson(res, 404, { error: 'Listing not found.' });
          db.prepare(`
            UPDATE food_listings
            SET status = ?, reject_reason = ?, deleted_at = ?, updated_at = datetime('now')
            WHERE id = ?
          `).run(status, status === 'REJECTED' ? (reason || 'Did not meet freshness guidelines') : null, status === 'DELETED' ? new Date().toISOString() : null, id);

          db.prepare('INSERT INTO notifications (id, user_id, title, body) VALUES (?, ?, ?, ?)')
            .run(crypto.randomUUID(), existing.donor_id, `Listing ${status.replace('_', ' ')}`, `${existing.title}${reason ? ' — ' + reason : ''}`);
          db.prepare('INSERT INTO audit_logs (id, actor_id, action, target_ref, details) VALUES (?, ?, ?, ?, ?)')
            .run(crypto.randomUUID(), user.id, `LISTING_${status}`, existing.listing_ref, reason || 'Updated by admin');

          const updated = db.prepare(`
            SELECT l.*, p.full_name AS donor_name, p.org_name AS donor_org
            FROM food_listings l JOIN profiles p ON p.id = l.donor_id WHERE l.id = ?
          `).get(id);
          return sendJson(res, 200, { listing: mapListingRow(updated) });
        }

        if (method === 'GET' && pathname === '/api/admin/reports') {
          const impact = getImpactStats();
          const topDonors = db.prepare(`
            SELECT COALESCE(p.org_name, p.full_name) AS donor,
                   COUNT(l.id) AS listings,
                   COALESCE(SUM(l.servings_total - l.servings_left), 0) AS rescued_servings
            FROM food_listings l
            JOIN profiles p ON p.id = l.donor_id
            WHERE l.status IN ('ACTIVE', 'CLAIMED_OUT')
            GROUP BY p.id
            ORDER BY rescued_servings DESC, listings DESC
            LIMIT 5
          `).all().map((d) => ({
            ...d,
            kg_saved: Number((Number(d.rescued_servings || 0) * 0.4).toFixed(1))
          }));
          return sendJson(res, 200, { ...impact, top_donors: topDonors });
        }

        if (method === 'GET' && pathname === '/api/admin/reports.csv') {
          const rows = db.prepare(`
            SELECT l.listing_ref, l.title, l.category, l.diet_type, l.listing_type,
                   l.servings_total, l.servings_left, l.deal_price, l.status,
                   l.pickup_location, l.created_at, COALESCE(p.org_name, p.full_name) AS donor
            FROM food_listings l JOIN profiles p ON p.id = l.donor_id
            ORDER BY l.created_at DESC
          `).all();
          const header = ['Listing Ref', 'Title', 'Donor', 'Category', 'Diet', 'Type', 'Servings Total', 'Servings Left', 'Deal Price INR', 'Status', 'Pickup Location', 'Created At'];
          const lines = [header.map(csvCell).join(',')];
          for (const r of rows) {
            lines.push([
              r.listing_ref, r.title, r.donor, r.category, r.diet_type, r.listing_type,
              r.servings_total, r.servings_left, r.deal_price, r.status, r.pickup_location, r.created_at
            ].map(csvCell).join(','));
          }
          res.writeHead(200, {
            'Content-Type': 'text/csv; charset=utf-8',
            'Content-Disposition': 'attachment; filename="surplus-food-report.csv"',
            'Cache-Control': 'no-store'
          });
          return res.end(lines.join('\r\n'));
        }
      }

      return sendJson(res, 404, { error: `Unknown API route: ${pathname}` });
    }

    // Serve static files from web/
    let relPath = pathname === '/' ? '/index.html' : pathname;
    if (relPath.includes('..')) {
      res.writeHead(400);
      return res.end('Bad request');
    }
    let filePath = path.join(WEB_DIR, relPath);
    if (!fs.existsSync(filePath) || fs.statSync(filePath).isDirectory()) {
      filePath = path.join(WEB_DIR, 'index.html');
    }
    const ext = path.extname(filePath).toLowerCase();
    const noCache = ['/', '/index.html', '/sw.js'].includes(relPath) || ext === '.html';
    res.writeHead(200, {
      'Content-Type': MIME_TYPES[ext] || 'application/octet-stream',
      'Cache-Control': noCache ? 'no-cache, no-store, must-revalidate' : 'public, max-age=3600'
    });
    fs.createReadStream(filePath).pipe(res);
  } catch (err) {
    console.error('[server error]', err);
    if (!res.headersSent) sendJson(res, 500, { error: err.message || 'Internal server error' });
  }
});

server.listen(PORT, HOST, () => {
  console.log(`Surplus Food Rescue server running at http://${HOST}:${PORT}`);
  console.log(`SQLite database connected at ${DB_PATH}`);
});
