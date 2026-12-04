import os, json, re, time, imaplib, email, email.policy
from html import unescape
from datetime import datetime, timezone
from decimal import Decimal
from pathlib import Path
from urllib.parse import urljoin, urlsplit, urlencode, unquote
import requests
from playwright.sync_api import TimeoutError as PlaywrightTimeout, sync_playwright

# Configuración del catálogo y de Supabase
URL_OBJETIVO = "https://italfrenos.cl/catalogos"
TABLA = "producto"
CAMPO_PRECIO = "precio"  # Cambiar si la columna tiene otro nombre.
CAMPO_SKU = "sku"
URL_BUSQUEDA = "https://italfrenos.cl/busquedas"
MAX_PAGINAS_POR_SKU = 20

# Nombres de las variables de entorno configuradas en CircleCI
NOMBRES_SECRETOS = {
    "SITE_USER": "SITE_USER",
    "SITE_PASSWORD": "SITE_PASSWORD",
    "MAIL_USER": "MAIL_USER",
    "MAIL_PASSWORD": "MAIL_PASSWORD",
    "SUPABASE_URL": "SUPABASE_URL",
    "SUPABASE_KEY": "SUPABASE_KEY",
}

def resolve_environment():
    # Permite configurar los nombres de las credenciales en CircleCI.
    for target, external in NOMBRES_SECRETOS.items():
        if not re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", external):
            raise ValueError(f"Nombre de variable inválido para {target}")
        value = os.environ.get(external)
        if target in ("MAIL_USER", "MAIL_PASSWORD"):
            source = external if value else "ausente"
            print(f"Configuración {target}: origen={source}", flush=True)
        if value:
            os.environ[target] = value
        elif external != target:
            os.environ.pop(target, None)


resolve_environment()

def load_config():
    raw = os.environ.get("SITE_CONFIG", "").strip()
    source = "SITE_CONFIG"
    if not raw:
        source = "site-config.example.json"
        raw = Path(__file__).with_name(source).read_text(encoding="utf-8-sig")
    try:
        config = json.loads(raw)
    except json.JSONDecodeError as exc:
        raise SystemExit(f"{source}: JSON inválido en línea {exc.lineno}, columna {exc.colno}. Se espera el contenido del archivo JSON.") from None
    if not isinstance(config, dict):
        raise SystemExit(f"{source}: se esperaba un objeto JSON.")
    return config

cfg = load_config()
cfg.update(catalog_url=URL_OBJETIVO, table=TABLA, db_price=CAMPO_PRECIO, db_sku=CAMPO_SKU)

from contextlib import contextmanager

@contextmanager
def open_mailbox():
    user = os.environ.get("MAIL_USER", "").strip()
    password = os.environ.get("MAIL_PASSWORD", "")
    if not re.fullmatch(r"[^\s@]+@[^\s@]+", user):
        raise RuntimeError("MAIL_USER debe contener la dirección completa del buzón.")
    if cfg["imap_host"].lower() == "imap.gmail.com":
        password = "".join(password.split())
        if len(password) != 16 or not password.isascii():
            raise RuntimeError("MAIL_PASSWORD debe contener los 16 caracteres de la contraseña de aplicación de Google.")
    with imaplib.IMAP4_SSL(cfg["imap_host"], timeout=20) as box:
        try:
            box.login(user, password)
        except imaplib.IMAP4.error as exc:
            if "AUTHENTICATIONFAILED" not in str(exc).upper():
                raise
            raise RuntimeError("El servidor IMAP rechazó las credenciales. Comprueba que MAIL_USER sea la cuenta que generó MAIL_PASSWORD y que la contraseña de aplicación siga vigente.") from None
        status, _ = box.select("INBOX", readonly=True)
        if status != "OK":
            raise RuntimeError("Autenticación correcta, pero no se pudo abrir INBOX.")
        yield box


def mailbox_code(start):
    with open_mailbox() as box:
        for _ in range(24):
            status, rows = box.uid("search", None, "FROM", '"' + cfg["sender"] + '"')
            if status != "OK":
                raise RuntimeError("Error al buscar correo")
            for uid in reversed(rows[0].split()[-10:]):
                _, data = box.uid("fetch", uid, "(BODY.PEEK[])")
                msg = email.message_from_bytes(data[0][1], policy=email.policy.default)
                date = msg["Date"].datetime if msg["Date"] else None
                if not date or not date.tzinfo or date.timestamp() < int(start):
                    continue
                if cfg["sender"].lower() not in [a.addr_spec.lower() for a in msg["From"].addresses]:
                    continue
                if not re.search(cfg["subject_regex"], str(msg["Subject"] or ""), re.I):
                    continue
                for kind in ("plain", "html"):
                    body = msg.get_body(preferencelist=(kind,))
                    if body is None:
                        continue
                    content = body.get_content()
                    if kind == "html":
                        content = unescape(re.sub(r"<[^>]+>", " ", content))
                    match = re.search(cfg["code_regex"], content, re.I)
                    if match:
                        return re.sub(r"\s+", "", match.group(1))
            time.sleep(5)
    raise RuntimeError("No llegó un código válido")

def product_from_row(text):
    cc = re.search(r"\bCC\s*:\s*([^\s]+)", text, re.I)
    sku = re.search(r"\bSKU\s*:\s*([^\s]+)", text, re.I)
    price = re.search(r"\$\s*((?:[0-9]{1,3}(?:\.[0-9]{3})+|[0-9]+))\s*\+\s*IVA\b", text, re.I)
    if not (cc and sku and price):
        raise ValueError("La fila no contiene CC, SKU y precio vigente +IVA")
    return {"codigo_producto": cc[1], "sku": sku[1], "precio": int(price[1].replace(".", ""))}

def complete_login(page, start):
    ready = page.locator(cfg["authenticated"]).or_(page.get_by_text(
        re.compile(r"^\s*(cerrar sesi[oó]n|salir|desconectarse)\s*$", re.I)
    )).filter(visible=True).first
    otp = page.locator("#cod1:visible")
    alert = page.locator(".swal2-popup:visible, .sweet-alert.visible").first
    for stage in ("inicio", "verificación"):
        states = ready.or_(alert)
        if stage == "inicio":
            states = states.or_(otp)
        try:
            states.first.wait_for(state="visible", timeout=30000)
        except PlaywrightTimeout as exc:
            if urlsplit(page.url).path.rstrip("/") == "/home":
                # Confirmar acceso por un precio visible en la línea conocida.
                page.goto(urljoin(cfg["catalog_url"], "/lineas/101/pastillas-de-freno/0/0/0/16/pagina-1"))
                price = page.get_by_text(re.compile(r"\$\s*[0-9][0-9.]*\s*\+\s*IVA\b", re.I)).filter(visible=True).first
                try:
                    (price.or_(otp) if stage == "inicio" else price).first.wait_for(state="visible", timeout=15000)
                except PlaywrightTimeout:
                    raise RuntimeError("Italfrenos volvió a /home y la página de Pastillas no mostró un precio +IVA ni una verificación pendiente.") from None
                if price.is_visible():
                    return
            else:
                raise RuntimeError(f"Estado desconocido tras {stage}. Ruta: {urlsplit(page.url).path}") from exc
        if alert.is_visible():
            raise RuntimeError(f"Italfrenos mostró una alerta durante {stage}. Revisa las credenciales o la verificación.")
        if ready.is_visible():
            return
        code = mailbox_code(start)
        if not re.fullmatch(r"[0-9]{6}", code):
            raise ValueError("Gmail devolvió un código con formato inesperado")
        for index, digit in enumerate(code, start=1):
            page.locator(f"#cod{index}").fill(digit)
        page.locator("#validarCodigo").click()

def load_products():
    products = {}
    offset = 0
    while True:
        response = requests.get(
            os.environ["SUPABASE_URL"].rstrip("/") + "/rest/v1/" + cfg["table"],
            headers=supabase_headers(),
            params={"select": cfg["db_sku"] + "," + cfg["db_price"],
                    "order": cfg["db_sku"] + ".asc", "offset": offset, "limit": 500},
            timeout=30)
        response.raise_for_status()
        rows = response.json(parse_float=Decimal)
        if not rows:
            break
        for row in rows:
            sku = row[cfg["db_sku"]]
            if not isinstance(sku, str) or not sku.strip() or sku != sku.strip():
                raise ValueError("Supabase contiene un SKU vacío o con espacios exteriores.")
            if sku in products:
                raise ValueError(f"SKU repetido al leer Supabase: {sku}")
            value = row[cfg["db_price"]]
            products[sku] = None if value is None else Decimal(str(value))
        # Continuar incluso si el servidor limita la respuesta a menos de 500 filas.
        offset += len(rows)
    return products


def exact_matches(texts, sku, url):
    matches = []
    for text in texts:
        label = re.search(r"\bSKU\s*:\s*([^\s]+)", text, re.I)
        if not label:
            raise ValueError("Una fila de búsqueda no contiene un SKU legible")
        if label[1] != sku:
            continue
        product = product_from_row(text)
        matches.append({**product, "url": url})
    return matches


def search_product(page, sku):
    url = URL_BUSQUEDA + "?" + urlencode({"busqueda": sku})
    matches = []
    visited = set()
    page_number = 1
    while url:
        if url in visited or len(visited) >= MAX_PAGINAS_POR_SKU:
            raise RuntimeError(f"Búsqueda incompleta para SKU {sku}: demasiadas páginas o ciclo")
        visited.add(url)
        response = page.goto(url, wait_until="domcontentloaded")
        if not response or not response.ok or urlsplit(page.url).path != urlsplit(url).path:
            raise RuntimeError(f"Navegación inesperada al buscar SKU {sku}")
        rows = page.locator(".contGrillasProductos .grilla").filter(visible=True)
        empty = page.get_by_text(re.compile(r"Lo sentimos, no hay resultado para", re.I)).filter(visible=True)
        rows.or_(empty).first.wait_for(state="visible", timeout=15000)
        if not rows.count():
            if page_number != 1:
                raise RuntimeError(f"Paginación vacía inesperada para SKU {sku}")
            return []
        matches.extend(exact_matches(rows.all_inner_texts(), sku, url))
        links = page.locator(".paginador a[href]").evaluate_all("items => items.map(a => a.href)")
        numbered = {}
        for link in links:
            parsed = urlsplit(link)
            number = re.search(r"/pagina-(\d+)/?$", parsed.path)
            if not number:
                continue
            if (parsed.netloc != urlsplit(URL_BUSQUEDA).netloc
                    or not unquote(parsed.path).startswith("/busquedas/" + sku + "/")):
                raise RuntimeError(f"Enlace de búsqueda inesperado para SKU {sku}")
            numbered[int(number[1])] = link
        if any(n > page_number for n in numbered):
            if page_number + 1 not in numbered:
                raise RuntimeError(f"Falta la página siguiente para SKU {sku}")
            page_number += 1
            url = numbered[page_number]
        else:
            url = None
    return matches


def catalog(products):
    prices = {}
    incidents = []
    report = Path("revision_sku.json")
    report.write_text("[]", encoding="utf-8")
    with sync_playwright() as driver:
        browser = driver.chromium.launch()
        page = browser.new_page()
        for name in ("SITE_USER", "SITE_PASSWORD"):
            if not os.environ.get(name):
                raise RuntimeError(f"CircleCI no entregó la credencial {name}")
        page.goto(cfg["login_url"])
        page.locator(cfg["username"]).fill(os.environ["SITE_USER"])
        page.locator(cfg["password"]).fill(os.environ["SITE_PASSWORD"])
        start = datetime.now(timezone.utc).timestamp()
        page.locator(cfg["submit"]).click()
        print("Comprobando inicio de sesión", flush=True)
        complete_login(page, start)
        page.route("**/*", lambda route: route.abort()
                   if route.request.resource_type in ("image", "media")
                   else route.continue_())
        for index, sku in enumerate(sorted(products), 1):
            print(f"Buscando SKU {index}/{len(products)}: {sku}", flush=True)
            matches = search_product(page, sku)
            values = {p["precio"] for p in matches}
            reason = None
            if not values:
                reason = "sin coincidencia exacta"
            elif len(values) > 1:
                reason = "precios contradictorios"
            elif products[sku] is None:
                reason = "precio vacío en Supabase"
            if reason:
                incidents.append({"sku": sku, "motivo": reason, "coincidencias": matches})
                report.write_text(json.dumps(incidents, ensure_ascii=False, indent=2), encoding="utf-8")
                print(f"Revisar SKU {sku}: {reason}; no se actualizará", flush=True)
            else:
                prices[sku] = Decimal(next(iter(values)))
        browser.close()
    print(f"Búsqueda terminada: {len(prices)} SKU comparables y {len(incidents)} para revisar", flush=True)
    return prices

def ident(name):
    return '"' + name.replace('"', '""') + '"'

def supabase_headers():
    key = os.environ["SUPABASE_KEY"].strip()
    headers = {"apikey": key}
    if not key.startswith(("sb_secret_", "sb_publishable_")):
        headers["Authorization"] = "Bearer " + key
    return headers


def apply_prices(changes):
    # La función SQL guarda precio y notificación en la misma transacción.
    if (cfg["table"], cfg["db_sku"], cfg["db_price"]) != ("producto", "sku", "precio"):
        raise RuntimeError("Adapta notificaciones_precios.sql antes de cambiar la tabla o columnas.")
    url = os.environ["SUPABASE_URL"].rstrip("/") + "/rest/v1/rpc/actualizar_precio_notificar"
    skus_actualizados = []
    details = []
    def save_report():
        Path("actualizados.json").write_text(json.dumps({
            "skus_actualizados": skus_actualizados, "actualizaciones": details
        }, ensure_ascii=False, indent=2), encoding="utf-8")
    save_report()
    for product_sku, amount in changes:
        # Sin reintentos automáticos: un timeout podría ocurrir después del commit.
        response = requests.post(url, headers=supabase_headers(),
            json={"p_sku": product_sku, "p_precio": int(Decimal(amount))}, timeout=30)
        if response.status_code == 404:
            raise RuntimeError("Falta instalar notificaciones_precios.sql en Supabase.")
        response.raise_for_status()
        rows = response.json()
        if not isinstance(rows, list) or len(rows) > 1:
            raise RuntimeError("Respuesta inesperada al actualizar precio y notificación.")
        if not rows:
            print(f"SKU {product_sku}: precio ya igual o mayor; sin nueva notificación", flush=True)
            continue
        row = rows[0]
        if (row["sku"] != product_sku or Decimal(str(row["precio_nuevo"])) != Decimal(amount)
                or Decimal(str(row["precio_anterior"])) >= Decimal(amount)):
            raise RuntimeError("La respuesta no confirma el aumento solicitado.")
        skus_actualizados.append(product_sku)
        details.append(row)
        save_report()
        print(row["texto"], flush=True)
    return len(skus_actualizados)


def main():
    if os.environ.get("CARGA_PRUEBA") == "1":
        raise RuntimeError("La carga inicial está retirada. Elimina CARGA_PRUEBA para actualizar por SKU.")
    products = load_products()
    print(f"Supabase: {len(products)} productos para consultar", flush=True)
    prices = catalog(products) if products else {}
    table, sku, price = (cfg[k] for k in ("table", "db_sku", "db_price"))
    changes = [(k, str(value)) for k, value in prices.items()
               if products[k] is not None and value > products[k]]
    sql = "-- Sin aumentos\n"
    if changes:
        sql = "-- Aplicar aumentos y notificaciones de forma conjunta.\n" + "\n".join(
            "SELECT * FROM public.actualizar_precio_notificar('" + k.replace("'", "''") + "', " + p + ");"
            for k, p in changes) + "\n"
    Path("aumentos.json").write_text(json.dumps([{"sku":k,"precio":p} for k,p in changes], ensure_ascii=False), encoding="utf8")
    Path("actualizar.sql").write_text(sql, encoding="utf8")
    updated = apply_prices(changes)
    print(f"{len(prices)} SKU escaneados, {len(changes)} aumentos detectados, {updated} precios actualizados.")

@contextmanager
def execution_progress():
    from threading import Event, Thread
    stopped = Event()
    started = time.monotonic()
    def report():
        while not stopped.wait(60):
            print(f"Proceso en ejecución: {int(time.monotonic() - started)} segundos transcurridos.", flush=True)
    reporter = Thread(target=report, daemon=True)
    reporter.start()
    try:
        yield
    finally:
        stopped.set()
        reporter.join()


if __name__ == "__main__":
    if os.environ.get("PRUEBA_GMAIL") == "1":
        with open_mailbox():
            print("Gmail OK: acceso a INBOX confirmado.")
    else:
        with execution_progress():
            main()
