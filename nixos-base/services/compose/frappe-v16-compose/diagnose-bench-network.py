import socket
import urllib.error
import urllib.request


for host, path in (
    ("pypi.org", "/simple/pip/"),
    ("files.pythonhosted.org", "/"),
    ("github.com", "/frappe/frappe.git/info/refs?service=git-upload-pack"),
):
    print(f"HTTPS probe: {host}{path}", flush=True)
    try:
        with urllib.request.urlopen(f"https://{host}{path}", timeout=10) as response:
            print(f"  HTTP {response.status}", flush=True)
    except urllib.error.HTTPError as error:
        print(f"  HTTP {error.code} (HTTPS reachable)", flush=True)
    except (urllib.error.URLError, OSError, TimeoutError) as error:
        reason = getattr(error, "reason", error)
        if isinstance(reason, socket.gaierror):
            category = "DNS failure"
        elif isinstance(reason, (TimeoutError, socket.timeout)):
            category = "timeout"
        else:
            category = type(reason).__name__
        print(f"  FAILED: {category}", flush=True)
