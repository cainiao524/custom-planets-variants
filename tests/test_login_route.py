"""Offline checks of the optional login route. These tests never open a socket."""
import importlib.util
import unittest
from pathlib import Path


spec = importlib.util.spec_from_file_location(
    "cpv_router", Path(__file__).resolve().parents[1] / "proxy/war_status_addon.py"
)
addon = importlib.util.module_from_spec(spec)
spec.loader.exec_module(addon)
Router = addon.ApiOnlyRouter


class LoginRouteTests(unittest.TestCase):
    def test_disabled_by_default_and_cannot_reenter_local_router(self):
        self.assertIsNone(Router.login_route(None, 40100, 40101))
        self.assertEqual(Router.login_route("127.0.0.1:7890", 40100, 40101), ("127.0.0.1", 7890))
        self.assertEqual(Router.login_route("[::1]:7890", 40100, 40101), ("::1", 7890))
        for bad in ("127.0.0.1:40100", "127.0.0.1:40101", "0.0.0.0:7890", "127.0.0.1:0"):
            with self.assertRaises(ValueError):
                Router.login_route(bad, 40100, 40101)

    def test_login_allowlist_is_exact(self):
        for host in ("X123.PlayFabAPI.com", "foo.bar.playfab.com", "playfab.com"):
            self.assertTrue(Router.login_host(host, 443))
            self.assertFalse(Router.login_host(host, 80))
        for host in (addon.HOST, "badplayfabapi.com", "playfab.com.example", "x@foo.playfab.com"):
            self.assertFalse(Router.login_host(host, 443))
