import os
import sqlite3
import secrets
import subprocess
import json
import hashlib
from datetime import datetime, timedelta
from functools import wraps
from flask import (Flask, render_template, request, redirect, url_for,
                   session, flash, send_from_directory, jsonify, g)
import bcrypt

app = Flask(__name__)
app.secret_key = os.environ.get('PORTAL_SECRET_KEY', secrets.token_hex(32))

DB_PATH = '/opt/portal/portal.db'
WG_CLIENTS_DIR = '/etc/wireguard/clients'
WG_CONF = '/etc/wireguard/wg0.conf'
DOWNLOADS_DIR = '/opt/portal/static/downloads'
PING_CACHE_FILE = '/opt/portal/ping_cache.json'
ADMIN_USERNAME = os.environ.get('ADMIN_USERNAME', 'HMFIC')
ADMIN_PASSWORD_HASH = os.environ.get('ADMIN_PASSWORD_HASH', '')


# ---------------------------------------------------------------------------
# Database
# ---------------------------------------------------------------------------

def get_db():
    if 'db' not in g:
        g.db = sqlite3.connect(DB_PATH)
        g.db.row_factory = sqlite3.Row
    return g.db


@app.teardown_appcontext
def close_db(e=None):
    db = g.pop('db', None)
    if db:
        db.close()


def init_db():
    db = sqlite3.connect(DB_PATH)
    db.executescript('''
        CREATE TABLE IF NOT EXISTS students (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            username TEXT UNIQUE NOT NULL,
            password_hash TEXT NOT NULL,
            range_number INTEGER NOT NULL,
            enabled INTEGER DEFAULT 1,
            agreement_accepted INTEGER DEFAULT 0,
            agreement_timestamp TEXT,
            agreement_ip TEXT,
            last_login TEXT,
            created_at TEXT DEFAULT CURRENT_TIMESTAMP
        );
        CREATE TABLE IF NOT EXISTS lab_objectives (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            lab_name TEXT NOT NULL,
            objective TEXT NOT NULL,
            sort_order INTEGER DEFAULT 0
        );
        CREATE TABLE IF NOT EXISTS student_progress (
            student_id INTEGER NOT NULL,
            objective_id INTEGER NOT NULL,
            completed_at TEXT,
            PRIMARY KEY (student_id, objective_id)
        );
        CREATE TABLE IF NOT EXISTS announcements (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            message TEXT NOT NULL,
            active INTEGER DEFAULT 1,
            created_at TEXT DEFAULT CURRENT_TIMESTAMP
        );
        CREATE TABLE IF NOT EXISTS audit_log (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            action TEXT NOT NULL,
            detail TEXT,
            ip TEXT,
            created_at TEXT DEFAULT CURRENT_TIMESTAMP
        );
    ''')
    db.commit()
    db.close()


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

def log_action(action, detail=None, ip=None):
    db = get_db()
    db.execute('INSERT INTO audit_log (action, detail, ip) VALUES (?,?,?)',
               (action, detail, ip or request.remote_addr))
    db.commit()


def get_student(username):
    return get_db().execute(
        'SELECT * FROM students WHERE username=?', (username,)).fetchone()


def check_password(plain, hashed):
    return bcrypt.checkpw(plain.encode(), hashed.encode())


def hash_password(plain):
    return bcrypt.hashpw(plain.encode(), bcrypt.gensalt()).decode()


def login_required(f):
    @wraps(f)
    def decorated(*args, **kwargs):
        if 'student' not in session:
            return redirect(url_for('login'))
        return f(*args, **kwargs)
    return decorated


def admin_required(f):
    @wraps(f)
    def decorated(*args, **kwargs):
        if not session.get('is_admin'):
            return redirect(url_for('admin_login'))
        return f(*args, **kwargs)
    return decorated


def get_wg_conf(username):
    student = get_student(username)
    if not student:
        return None
    path = os.path.join(WG_CLIENTS_DIR, f'student{student["range_number"]}.conf')
    if os.path.exists(path):
        with open(path) as f:
            return f.read()
    return None


def natural_sort_key(s):
    import re
    return [int(c) if c.isdigit() else c.lower() for c in re.split(r'(\d+)', s)]


def ping_host(ip):
    try:
        result = subprocess.run(['ping', '-c', '1', '-W', '2', ip],
                                capture_output=True, timeout=5)
        return result.returncode == 0
    except Exception:
        return False


def get_ping_cache():
    if os.path.exists(PING_CACHE_FILE):
        try:
            with open(PING_CACHE_FILE) as f:
                data = json.load(f)
            age = datetime.utcnow() - datetime.fromisoformat(data.get('timestamp', '2000-01-01'))
            if age < timedelta(minutes=10):
                return data
        except Exception:
            pass
    return None


def run_ping_check(num_ranges):
    results = {}
    for n in range(1, num_ranges + 1):
        base = f'192.168.{n}'
        results[n] = {
            'dc1': ping_host(f'{base}.10'),
            'dc2': ping_host(f'{base}.11'),
            'srv01': ping_host(f'{base}.22'),
            'ws01': ping_host(f'{base}.31'),
            'attackbox': ping_host(f'{base}.50'),
        }
    cache = {'timestamp': datetime.utcnow().isoformat(), 'ranges': results}
    with open(PING_CACHE_FILE, 'w') as f:
        json.dump(cache, f)
    return cache


# ---------------------------------------------------------------------------
# Student routes
# ---------------------------------------------------------------------------

@app.route('/')
def index():
    return redirect(url_for('login'))


@app.route('/studentlogin', methods=['GET', 'POST'])
def login():
    if request.method == 'POST':
        username = request.form.get('username', '').strip().lower()
        password = request.form.get('password', '')
        student = get_student(username)
        if not student or not student['enabled'] or not check_password(password, student['password_hash']):
            flash('Invalid credentials or account disabled.', 'error')
            return render_template('login.html')
        session.clear()
        session['student'] = username
        session['range_number'] = student['range_number']
        get_db().execute('UPDATE students SET last_login=? WHERE username=?',
                         (datetime.utcnow().isoformat(), username))
        get_db().commit()
        log_action('student_login', username)
        if not student['agreement_accepted']:
            return redirect(url_for('agreement'))
        return redirect(url_for('dashboard'))
    return render_template('login.html')


@app.route('/logout')
def logout():
    session.clear()
    return redirect(url_for('login'))


@app.route('/agreement', methods=['GET', 'POST'])
@login_required
def agreement():
    if request.method == 'POST':
        db = get_db()
        db.execute('''UPDATE students SET agreement_accepted=1, agreement_timestamp=?, agreement_ip=?
                      WHERE username=?''',
                   (datetime.utcnow().isoformat(), request.remote_addr, session['student']))
        db.commit()
        log_action('agreement_accepted', session['student'])
        return redirect(url_for('dashboard'))
    return render_template('agreement.html')


@app.route('/dashboard')
@login_required
def dashboard():
    student = get_student(session['student'])
    if not student['agreement_accepted']:
        return redirect(url_for('agreement'))
    db = get_db()
    labs = sorted(db.execute('SELECT * FROM lab_objectives ORDER BY sort_order').fetchall(),
                  key=lambda r: (natural_sort_key(r['lab_name']), r['sort_order']))
    completed = {row['objective_id'] for row in
                 db.execute('SELECT objective_id FROM student_progress WHERE student_id=?',
                             (student['id'],)).fetchall()}
    announcement = db.execute(
        'SELECT message FROM announcements WHERE active=1 ORDER BY id DESC LIMIT 1').fetchone()
    wg_conf = get_wg_conf(session['student'])
    downloads = sorted(f for f in os.listdir(DOWNLOADS_DIR)
                       if os.path.isfile(os.path.join(DOWNLOADS_DIR, f))) if os.path.isdir(DOWNLOADS_DIR) else []
    return render_template('student.html', student=student, labs=labs,
                           completed=completed, announcement=announcement,
                           wg_conf=wg_conf, downloads=downloads)


@app.route('/complete_objective', methods=['POST'])
@login_required
def complete_objective():
    objective_id = request.form.get('objective_id')
    if not objective_id:
        return redirect(url_for('dashboard'))
    student = get_student(session['student'])
    db = get_db()
    existing = db.execute('SELECT 1 FROM student_progress WHERE student_id=? AND objective_id=?',
                          (student['id'], objective_id)).fetchone()
    if existing:
        db.execute('DELETE FROM student_progress WHERE student_id=? AND objective_id=?',
                   (student['id'], objective_id))
    else:
        db.execute('INSERT INTO student_progress (student_id, objective_id, completed_at) VALUES (?,?,?)',
                   (student['id'], objective_id, datetime.utcnow().isoformat()))
    db.commit()
    return redirect(url_for('dashboard'))


@app.route('/download/wireguard')
@login_required
def download_wg():
    student = get_student(session['student'])
    filename = f'student{student["range_number"]}.conf'
    log_action('wg_download', session['student'])
    return send_from_directory(WG_CLIENTS_DIR, filename,
                               as_attachment=True,
                               download_name=f'superrange-{session["student"]}.conf')


@app.route('/downloads/<path:filename>')
@login_required
def download_file(filename):
    log_action('file_download', filename)
    return send_from_directory(DOWNLOADS_DIR, filename, as_attachment=True)


# ---------------------------------------------------------------------------
# Admin routes
# ---------------------------------------------------------------------------

@app.route('/bossman', methods=['GET', 'POST'])
def admin_login():
    if request.method == 'POST':
        username = request.form.get('username', '')
        password = request.form.get('password', '')
        if (username == ADMIN_USERNAME and ADMIN_PASSWORD_HASH
                and bcrypt.checkpw(password.encode(), ADMIN_PASSWORD_HASH.encode())):
            session['is_admin'] = True
            log_action('admin_login')
            return redirect(url_for('admin_dashboard'))
        flash('Invalid credentials.', 'error')
    return render_template('admin_login.html')


@app.route('/bossman/logout')
def admin_logout():
    session.pop('is_admin', None)
    return redirect(url_for('admin_login'))


@app.route('/bossman/dashboard')
@admin_required
def admin_dashboard():
    db = get_db()
    students = db.execute('SELECT * FROM students ORDER BY range_number').fetchall()
    announcement = db.execute(
        'SELECT * FROM announcements WHERE active=1 ORDER BY id DESC LIMIT 1').fetchone()
    ping_data = get_ping_cache()
    download_files = sorted(f for f in os.listdir(DOWNLOADS_DIR)
                            if os.path.isfile(os.path.join(DOWNLOADS_DIR, f))) if os.path.isdir(DOWNLOADS_DIR) else []
    lab_objectives = db.execute('SELECT * FROM lab_objectives ORDER BY lab_name, sort_order').fetchall()
    lab_objectives = sorted(db.execute('SELECT * FROM lab_objectives ORDER BY sort_order').fetchall(),
                            key=lambda r: (natural_sort_key(r['lab_name']), r['sort_order']))
    labs_totals = {}
    for obj in lab_objectives:  # already natural-sorted
        labs_totals[obj['lab_name']] = labs_totals.get(obj['lab_name'], 0) + 1
    lab_progress = {}
    for row in db.execute('''SELECT sp.student_id, lo.lab_name, COUNT(*) as cnt
                             FROM student_progress sp
                             JOIN lab_objectives lo ON lo.id = sp.objective_id
                             GROUP BY sp.student_id, lo.lab_name''').fetchall():
        lab_progress.setdefault(row['student_id'], {})[row['lab_name']] = row['cnt']
    return render_template('admin.html', students=students, announcement=announcement,
                           ping_data=ping_data, download_files=download_files,
                           lab_objectives=lab_objectives, labs_totals=labs_totals,
                           lab_progress=lab_progress)


@app.route('/bossman/reset_password', methods=['POST'])
@admin_required
def admin_reset_password():
    username = request.form.get('username')
    new_password = secrets.token_urlsafe(15)
    db = get_db()
    db.execute('UPDATE students SET password_hash=? WHERE username=?',
               (hash_password(new_password), username))
    db.commit()
    log_action('admin_reset_password', username)
    # Update passwords file
    _update_passwords_file(username, new_password)
    flash(f'Password for {username} reset to: {new_password}', 'success')
    return redirect(url_for('admin_dashboard'))


def _update_passwords_file(username, new_password):
    pw_file = '/opt/portal/student-passwords.txt'
    lines = []
    try:
        with open(pw_file) as f:
            lines = [l for l in f.readlines() if not l.startswith(f'{username}:')]
    except FileNotFoundError:
        pass
    lines.append(f'{username}: {new_password}\n')
    lines.sort()
    with open(pw_file, 'w') as f:
        f.writelines(lines)


@app.route('/bossman/download_passwords')
@admin_required
def admin_download_passwords():
    pw_file = '/opt/portal/student-passwords.txt'
    log_action('admin_download_passwords')
    return send_from_directory('/opt/portal', 'student-passwords.txt',
                               as_attachment=True,
                               download_name='student-passwords.txt')


@app.route('/bossman/toggle_student', methods=['POST'])
@admin_required
def admin_toggle_student():
    username = request.form.get('username')
    db = get_db()
    student = get_student(username)
    new_state = 0 if student['enabled'] else 1
    db.execute('UPDATE students SET enabled=? WHERE username=?', (new_state, username))
    db.commit()
    log_action('admin_toggle_student', f'{username} enabled={new_state}')
    return redirect(url_for('admin_dashboard'))


@app.route('/bossman/regen_wg', methods=['POST'])
@admin_required
def admin_regen_wg():
    username = request.form.get('username')
    student = get_student(username)
    if not student:
        flash('Student not found.', 'error')
        return redirect(url_for('admin_dashboard'))
    n = student['range_number']
    try:
        new_privkey = subprocess.check_output(['wg', 'genkey']).decode().strip()
        new_pubkey = subprocess.check_output(
            ['wg', 'pubkey'], input=new_privkey.encode()).decode().strip()

        # Read server public key
        with open('/etc/wireguard/server_public.key') as f:
            server_pubkey = f.read().strip()
        try:
            public_ip = subprocess.check_output(
                ['curl', '-sf', '--max-time', '5',
                 'http://169.254.169.254/latest/meta-data/public-ipv4']).decode().strip()
        except subprocess.CalledProcessError:
            # Not on AWS — read endpoint from existing client config
            existing_conf = os.path.join(WG_CLIENTS_DIR, f'student{n}.conf')
            public_ip = '127.0.0.1'
            if os.path.exists(existing_conf):
                for line in open(existing_conf):
                    if line.strip().startswith('Endpoint'):
                        public_ip = line.split('=', 1)[1].strip().rsplit(':', 1)[0]
                        break

        client_ip = f'172.16.100.{n + 1}'
        conf_path = os.path.join(WG_CLIENTS_DIR, f'student{n}.conf')
        with open(conf_path, 'w') as f:
            f.write(f'[Interface]\nAddress = {client_ip}/32\nPrivateKey = {new_privkey}\n\n'
                    f'[Peer]\nPublicKey = {server_pubkey}\nEndpoint = {public_ip}:51820\n'
                    f'AllowedIPs = 192.168.{n}.31/32, 192.168.{n}.50/32, 192.168.{n}.51/32\nPersistentKeepalive = 25\n')
        os.chmod(conf_path, 0o600)

        # Update peer in running WireGuard (requires sudo via sudoers)
        subprocess.run(['sudo', 'wg', 'set', 'wg0', 'peer', new_pubkey,
                        'allowed-ips', f'{client_ip}/32'], check=True)
        log_action('admin_regen_wg', username)
        flash(f'WireGuard keys regenerated for {username}. Student must re-download config.', 'success')
    except Exception as e:
        flash(f'Key regen failed: {e}', 'error')
    return redirect(url_for('admin_dashboard'))


@app.route('/bossman/import_objectives', methods=['POST'])
@admin_required
def admin_import_objectives():
    content = request.form.get('content', '').strip()
    replace = request.form.get('replace') == '1'
    db = get_db()
    if replace:
        db.execute('DELETE FROM student_progress WHERE objective_id IN (SELECT id FROM lab_objectives)')
        db.execute('DELETE FROM lab_objectives')
    current_lab = None
    sort_order = 0
    imported = 0
    for line in content.splitlines():
        line = line.strip()
        if not line:
            continue
        if line.startswith('-'):
            objective = line.lstrip('-').strip()
            if current_lab and objective:
                sort_order += 1
                db.execute('INSERT INTO lab_objectives (lab_name, objective, sort_order) VALUES (?,?,?)',
                           (current_lab, objective, sort_order))
                imported += 1
        else:
            current_lab = line
            sort_order = db.execute('SELECT COALESCE(MAX(sort_order),0) FROM lab_objectives WHERE lab_name=?',
                                    (current_lab,)).fetchone()[0]
    db.commit()
    log_action('admin_import_objectives', f'{imported} objectives imported')
    flash(f'Imported {imported} objectives.', 'success')
    return redirect(url_for('admin_dashboard'))


@app.route('/bossman/student/<username>')
@admin_required
def admin_student_detail(username):
    student = get_student(username)
    if not student:
        flash('Student not found.', 'error')
        return redirect(url_for('admin_dashboard'))
    db = get_db()
    lab_objectives = sorted(db.execute('SELECT * FROM lab_objectives ORDER BY sort_order').fetchall(),
                            key=lambda r: (natural_sort_key(r['lab_name']), r['sort_order']))
    completed = {row['objective_id'] for row in
                 db.execute('SELECT objective_id FROM student_progress WHERE student_id=?',
                            (student['id'],)).fetchall()}
    total_objectives = len(lab_objectives)
    total_done = len(completed)
    return render_template('student_detail.html', student=student, lab_objectives=lab_objectives,
                           completed=completed, total_objectives=total_objectives, total_done=total_done)


@app.route('/bossman/add_objective', methods=['POST'])
@admin_required
def admin_add_objective():
    lab_name = request.form.get('lab_name', '').strip()
    objective = request.form.get('objective', '').strip()
    if lab_name and objective:
        db = get_db()
        max_order = db.execute('SELECT COALESCE(MAX(sort_order),0) FROM lab_objectives WHERE lab_name=?',
                               (lab_name,)).fetchone()[0]
        db.execute('INSERT INTO lab_objectives (lab_name, objective, sort_order) VALUES (?,?,?)',
                   (lab_name, objective, max_order + 1))
        db.commit()
        log_action('admin_add_objective', f'{lab_name}: {objective}')
    return redirect(url_for('admin_dashboard'))


@app.route('/bossman/delete_objective', methods=['POST'])
@admin_required
def admin_delete_objective():
    objective_id = request.form.get('objective_id')
    db = get_db()
    db.execute('DELETE FROM lab_objectives WHERE id=?', (objective_id,))
    db.execute('DELETE FROM student_progress WHERE objective_id=?', (objective_id,))
    db.commit()
    log_action('admin_delete_objective', objective_id)
    return redirect(url_for('admin_dashboard'))


@app.route('/bossman/upload_file', methods=['POST'])
@admin_required
def admin_upload_file():
    f = request.files.get('file')
    if not f or not f.filename:
        flash('No file selected.', 'error')
        return redirect(url_for('admin_dashboard'))
    filename = os.path.basename(f.filename)
    os.makedirs(DOWNLOADS_DIR, exist_ok=True)
    f.save(os.path.join(DOWNLOADS_DIR, filename))
    log_action('admin_upload_file', filename)
    flash(f'Uploaded: {filename}', 'success')
    return redirect(url_for('admin_dashboard'))


@app.route('/bossman/delete_file', methods=['POST'])
@admin_required
def admin_delete_file():
    filename = os.path.basename(request.form.get('filename', ''))
    path = os.path.join(DOWNLOADS_DIR, filename)
    if filename and os.path.isfile(path):
        os.remove(path)
        log_action('admin_delete_file', filename)
        flash(f'Deleted: {filename}', 'success')
    else:
        flash('File not found.', 'error')
    return redirect(url_for('admin_dashboard'))


@app.route('/bossman/announce', methods=['POST'])
@admin_required
def admin_announce():
    message = request.form.get('message', '').strip()
    db = get_db()
    db.execute('UPDATE announcements SET active=0')
    if message:
        db.execute('INSERT INTO announcements (message) VALUES (?)', (message,))
    db.commit()
    log_action('admin_announce', message[:80])
    return redirect(url_for('admin_dashboard'))


@app.route('/bossman/ping_check')
@admin_required
def admin_ping_check():
    db = get_db()
    num_ranges = db.execute('SELECT MAX(range_number) FROM students').fetchone()[0] or 0
    data = run_ping_check(num_ranges)
    return jsonify(data)


@app.route('/bossman/bulk_download')
@admin_required
def admin_bulk_download():
    import zipfile, io
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, 'w') as zf:
        for f in os.listdir(WG_CLIENTS_DIR):
            if f.endswith('.conf'):
                zf.write(os.path.join(WG_CLIENTS_DIR, f), f)
    buf.seek(0)
    from flask import Response
    log_action('admin_bulk_download')
    return Response(buf, mimetype='application/zip',
                    headers={'Content-Disposition': 'attachment; filename=all-wg-configs.zip'})


# ---------------------------------------------------------------------------
# CLI: init and seed students
# ---------------------------------------------------------------------------

def seed_students(num_students):
    db = sqlite3.connect(DB_PATH)
    passwords = {}
    for i in range(1, num_students + 1):
        username = f'student{i}'
        password = secrets.token_urlsafe(15)
        pw_hash = bcrypt.hashpw(password.encode(), bcrypt.gensalt()).decode()
        db.execute('DELETE FROM students WHERE username=?', (username,))
        db.execute('INSERT INTO students (username, password_hash, range_number) VALUES (?,?,?)',
                   (username, pw_hash, i))
        passwords[username] = password
    db.commit()
    db.close()
    return passwords


if __name__ == '__main__':
    import sys
    if len(sys.argv) > 1 and sys.argv[1] == 'init':
        init_db()
        num = int(sys.argv[2]) if len(sys.argv) > 2 else 1
        passwords = seed_students(num)
        print('Student credentials:')
        for user, pw in passwords.items():
            print(f'  {user}: {pw}')
        # Write passwords to file for operator
        with open('/opt/portal/student-passwords.txt', 'w') as f:
            for user, pw in passwords.items():
                f.write(f'{user}: {pw}\n')
        print('Passwords saved to /opt/portal/student-passwords.txt')
    else:
        app.run(host='127.0.0.1', port=5000)
