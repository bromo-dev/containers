"""Send signed Feishu cards without logging webhook credentials."""

import base64
import hashlib
import hmac
import json
import os
import time
from urllib.parse import urlsplit
from urllib.request import Request, urlopen


class DeliveryError(RuntimeError):
    """The bot could not confirm delivery."""


def card(title, details, links, alert=False):
    actions = [{"tag": "button", "text": {"tag": "plain_text", "content": label},
                "url": url, "type": "default"} for label, url in links]
    return {"msg_type": "interactive", "card": {
        "header": {"template": "red" if alert else "blue",
                   "title": {"tag": "plain_text", "content": title}},
        "elements": [{"tag": "div", "text": {"tag": "plain_text", "content": details}},
                     {"tag": "action", "actions": actions}]}}


def send(message):
    url = os.environ.get("FEISHU_WEBHOOK_URL", "")
    secret = os.environ.get("FEISHU_WEBHOOK_SECRET", "")
    endpoint = urlsplit(url)
    if (endpoint.scheme != "https" or endpoint.netloc != "open.feishu.cn"
            or not endpoint.path.startswith("/open-apis/bot/v2/hook/") or not secret):
        raise DeliveryError("Configure a Feishu webhook URL and signing secret")
    for attempt in range(4):
        timestamp = str(int(time.time()))
        key = f"{timestamp}\n{secret}".encode()
        sign = base64.b64encode(hmac.new(key, b"", hashlib.sha256).digest()).decode()
        data = json.dumps(dict(message, timestamp=timestamp, sign=sign)).encode()
        request = Request(url, data, {"Content-Type": "application/json"})
        try:
            with urlopen(request, timeout=15) as response:
                if json.load(response).get("code") == 0:
                    return
        except (OSError, ValueError, AttributeError):
            pass  # Never include the webhook URL or response body in workflow logs.
        if attempt < 3:
            time.sleep(2 ** attempt)
    raise DeliveryError("Feishu delivery failed after four attempts")
