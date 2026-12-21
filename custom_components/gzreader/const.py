"""Constants for the GZreader integration."""
DOMAIN = "gzreader"
CONF_URL = "url"
CONF_TOKEN = "token"
CONF_VERIFY_SSL = "verify_ssl"
SCAN_SECONDS = 60
# (what a Kindle's card can be asked to do on the hub: server.py's ACTIONS)
ACTIONS = {"restart": "Restart GZreader", "update": "Install update", "backup": "Back up now", "signins": "Take sign-ins again"}
SERVICE_NOTIFY = "send_notification"
ATTR_TITLE = "title"
ATTR_MESSAGE = "message"
ATTR_TIMEOUT = "timeout"
ATTR_EVERYONE = "everyone"
