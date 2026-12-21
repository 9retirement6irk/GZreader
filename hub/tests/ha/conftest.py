"""Home Assistant's own test kit (pytest-homeassistant-custom-component) for custom_components/gzreader."""
import os
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", ".."))
sys.path.insert(0, ROOT)  # (custom_components/gzreader)
sys.path.insert(0, os.path.join(ROOT, "hub"))  # (the hub itself: gzhub)
sys.path.insert(0, os.path.join(ROOT, "hub", "tests"))  # (test_hub's start_hub and Client)

pytest_plugins = "pytest_homeassistant_custom_component"
