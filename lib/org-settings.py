"""Turn a company settings file (see docs/org-example.yml) into the files dataden applies.

    python3 org-settings.py SETTINGS.yml OUT_DIR

The file is data, never run. Unknown keys and wrong types are refused with a clear message, so a
typo doesn't go unnoticed. Writes into OUT_DIR: org.conf, vscode-extensions.txt, Brewfile,
apt.txt, mcp-config.json, certs/company.crt, gitleaks.toml (only what is set) and a copy of the file.
"""
import json
import os
import re
import shutil
import sys

import yaml

TEXT = {   # key -> org.conf name
    "name": "NAME",
    "atlassian_site": "ATLASSIAN_SITE",
    "service_desk": "SERVICE_DESK",
    "github_host": "GITHUB_HOST",
    "pulsar_url": "PULSAR_ADMIN_URL",
    "wsl_memory": "WSL_MEMORY",
    "wsl_networking": "WSL_NETWORKING",
}
LISTS = {   # key -> pattern every entry must match
    "vscode_extensions": r"[A-Za-z0-9-]+\.[A-Za-z0-9.-]+",
    "brew": r"[A-Za-z0-9@._+/-]+",
    "apt": r"[a-z0-9][a-z0-9.+-]*",
}
OTHER = ["network_checks", "mcp_servers", "certificates", "secret_patterns"]
KNOWN = list(TEXT) + list(LISTS) + OTHER


class Bad(Exception):
    pass


def text(key, value):
    if isinstance(value, bool) or not isinstance(value, (str, int, float)):
        raise Bad(f"{key}: expected a single value")
    value = str(value).strip()
    if "\n" in value:
        raise Bad(f"{key}: expected one line")
    return value


def text_list(key, value, pattern):
    if not isinstance(value, list):
        raise Bad(f"{key}: expected a list (lines starting with - )")
    out = [text(key, v) for v in value]
    for v in out:
        if not re.fullmatch(pattern, v):
            raise Bad(f"{key}: \"{v}\" doesn't look like a name")
    return out


def mapping(key, value):
    if not isinstance(value, dict):
        raise Bad(f"{key}: expected name: value lines")
    return value


def convert(settings, out):
    os.makedirs(out, exist_ok=True)
    unknown = [k for k in settings if k not in KNOWN]
    if unknown:
        raise Bad(f"unknown setting \"{unknown[0]}\". Known: {', '.join(KNOWN)}")
    s = {k: v for k, v in settings.items() if v is not None}   # "key:" with nothing after = not set

    if "service_desk" in s and not re.fullmatch(r"https://[A-Za-z0-9.-]+/servicedesk/customer/portal/[0-9]+/?",
                                                  text("service_desk", s["service_desk"])):
        raise Bad("service_desk: expected the portal's link, like https://acme.atlassian.net/servicedesk/customer/portal/1")
    conf = []
    for key, name in TEXT.items():
        if key in s:
            conf.append(f"{name}={json.dumps(text(key, s[key]), ensure_ascii=False)}")
    if "network_checks" in s:
        checks = []
        for name, url in mapping("network_checks", s["network_checks"]).items():
            name, url = text("network_checks", name), text("network_checks", url)
            if not url.startswith(("https://", "http://")) or re.search(r"[|;\"]", name + url):
                raise Bad(f"network_checks: \"{name}\" needs a plain https:// URL")
            checks.append(f"{name}|{url}")
        conf.append(f"NET_CHECKS={json.dumps(';'.join(checks), ensure_ascii=False)}")
    write(out, "org.conf", conf)

    for key, pattern in LISTS.items():
        if key in s:
            items = text_list(key, s[key], pattern)
            if key == "brew":
                items = [f'brew "{i}"' for i in items]
            write(out, {"vscode_extensions": "vscode-extensions.txt", "brew": "Brewfile", "apt": "apt.txt"}[key], items)

    if "mcp_servers" in s:
        servers = mapping("mcp_servers", s["mcp_servers"])
        for name, server in servers.items():
            if not isinstance(server, dict) or not ("url" in server or "command" in server):
                raise Bad(f"mcp_servers: {name} needs a url (or a command)")
        with open(os.path.join(out, "mcp-config.json"), "w") as f:
            json.dump({"mcpServers": servers}, f, indent=2)
            f.write("\n")

    if "certificates" in s:
        pem = text_block("certificates", s["certificates"])
        if "-----BEGIN CERTIFICATE-----" not in pem:
            raise Bad("certificates: paste the certificates as text, starting with -----BEGIN CERTIFICATE-----")
        os.makedirs(os.path.join(out, "certs"), exist_ok=True)
        write(out, "certs/company.crt", [pem.strip()])

    if "secret_patterns" in s:
        rules = ["[extend]", "useDefault = true"]
        if not isinstance(s["secret_patterns"], list):
            raise Bad("secret_patterns: expected a list (lines starting with - )")
        for p in s["secret_patterns"]:
            if not isinstance(p, dict) or "id" not in p or "regex" not in p:
                raise Bad("secret_patterns: every pattern needs an id and a regex")
            regex = text("secret_patterns", p["regex"])
            try:
                re.compile(regex)
            except re.error as e:
                raise Bad(f"secret_patterns: the regex of {p['id']} is invalid ({e})")
            if "'''" in regex:
                raise Bad(f"secret_patterns: the regex of {p['id']} can't contain '''")
            rules += ["", "[[rules]]", f"id = {json.dumps(text('secret_patterns', p['id']))}"]
            if "description" in p:
                rules.append(f"description = {json.dumps(text('secret_patterns', p['description']))}")
            rules.append(f"regex = '''{regex}'''")
            if "keywords" in p:
                rules.append(f"keywords = {json.dumps(text_list('secret_patterns', p['keywords'], r'.+'))}")
        write(out, "gitleaks.toml", rules)


def text_block(key, value):
    if not isinstance(value, str):
        raise Bad(f"{key}: expected text (start with {key}: | and indent the lines below it)")
    return value


def write(out, name, lines):
    with open(os.path.join(out, name), "w") as f:
        f.write("".join(line + "\n" for line in lines))


def main():
    src, out = sys.argv[1], sys.argv[2]
    label = os.path.basename(src)
    try:
        with open(src) as f:
            settings = yaml.safe_load(f)
        if settings is None:
            settings = {}
        if not isinstance(settings, dict):
            raise Bad("expected settings (key: value lines)")
        convert(settings, out)
        shutil.copyfile(src, os.path.join(out, "settings.yml"))
    except yaml.YAMLError as e:
        mark = getattr(e, "problem_mark", None)
        where = f" on line {mark.line + 1}" if mark else ""
        sys.exit(f"{label}: not valid YAML{where} ({getattr(e, 'problem', None) or e})")
    except Bad as e:
        sys.exit(f"{label}: {e}")
    except OSError as e:
        sys.exit(f"{label}: {e.strerror}")


main()
