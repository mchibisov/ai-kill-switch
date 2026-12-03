import ipaddress
import json
from pathlib import Path
import runpy
import tempfile
import unittest
from unittest.mock import patch


AUDIT = runpy.run_path(str(Path(__file__).resolve().parents[1] / "bin/vpn-audit"))
Target = AUDIT["Target"]
GeoData = AUDIT["GeoData"]
HOST = "api.openai.com"
IP = ipaddress.ip_address("192.0.2.7")
IP6 = ipaddress.ip_address("2001:db8::7")
OUTBOUNDS = [
    {"tag": "vpn", "protocol": "vless"},
    {"tag": "direct", "protocol": "freedom"},
    {"tag": "block", "protocol": "blackhole"},
]


def varint(value):
    if value < 128:
        return bytes([value])
    return bytes([128 | (value & 127)]) + varint(value >> 7)


def field(number, value):
    if isinstance(value, int):
        return varint(number << 3) + varint(value)
    return varint(number << 3 | 2) + varint(len(value)) + value


class RouteTest(unittest.TestCase):
    def evaluate(self, rules, *, strategy="AsIs", host=HOST, ips=(), answers=None,
                 protocol="tls", network="tcp", port=443, inbound="tun", data=None):
        target = Target(host, ips, network, port, protocol, inbound)
        return AUDIT["route"](
            target, {"domainStrategy": strategy, "rules": rules}, OUTBOUNDS,
            data or GeoData(None), answers,
        )[0]

    def test_domain_strategies_and_original_ip(self):
        rules = [
            {"ip": ["192.0.2.0/24"], "outboundTag": "direct"},
            {"domain": ["domain:openai.com"], "outboundTag": "vpn"},
        ]
        for strategy in ("AsIs", "IPIfNonMatch", "IPOnDemand"):
            with self.subTest(strategy=strategy):
                self.assertEqual(self.evaluate(rules, strategy=strategy, answers=(IP,)),
                                 "direct" if strategy == "IPOnDemand" else "proxy")
                self.assertEqual(self.evaluate(rules, strategy=strategy, ips=(IP,)), "direct")
                self.assertEqual(self.evaluate(rules, strategy=strategy, host="", ips=(IP,)), "direct")
        self.assertEqual(self.evaluate(rules[:1], strategy="IPIfNonMatch", answers=(IP,)), "direct")
        self.assertEqual(self.evaluate(rules[:1], strategy="IPIfNonMatch"), "unknown")
        self.assertEqual(self.evaluate(rules[:1], strategy="IPIfNonMatch", answers=()), "proxy")

    def test_system_dns_fallback(self):
        xray = {
            "routing": {"domainStrategy": "IPIfNonMatch", "rules": [{"ip": ["192.0.2.0/24"], "outboundTag": "direct"}]},
            "outbounds": OUTBOUNDS,
            "inbounds": [{"tag": "tun", "protocol": "tun", "sniffing": {"enabled": True, "destOverride": ["tls"]}}],
        }
        audit_host = AUDIT["audit_host"]
        self.assertEqual(audit_host(HOST, xray, GeoData(None))[0], "unknown")
        with patch.dict(audit_host.__globals__, {"resolve": lambda host: ["192.0.2.7"]}):
            self.assertEqual(audit_host(HOST, xray, GeoData(None), system_dns=True)[0], "direct")
        with patch.dict(audit_host.__globals__, {"resolve": lambda host: ["203.0.113.9"]}):
            self.assertEqual(audit_host(HOST, xray, GeoData(None), system_dns=True)[0], "proxy")
        with patch.dict(audit_host.__globals__, {"resolve": lambda host: []}):
            self.assertEqual(audit_host(HOST, xray, GeoData(None), system_dns=True)[0], "proxy")

    def test_conditional_rules_use_and_and_preserve_order(self):
        rule = {
            "domain": ["full:" + HOST], "ip": ["2001:db8::/32"], "network": "udp",
            "port": "440-445", "protocol": ["quic"], "inboundTag": ["tun"],
            "outboundTag": "direct",
        }
        target = {"ips": (IP6,), "network": "udp", "protocol": "quic"}
        self.assertEqual(self.evaluate([rule], **target), "direct")
        for changed in ({"ips": (IP,)}, {"network": "tcp"}, {"protocol": "tls"},
                        {"port": 80}, {"inbound": "other"}, {"host": "claude.ai"}):
            with self.subTest(changed=changed):
                self.assertEqual(self.evaluate([rule], **(target | changed)), "proxy")
        self.assertEqual(self.evaluate([{"network": "udp", "outboundTag": "block"}, rule], **target), "blocked")

    def test_unknown_geo_rule_is_not_silently_skipped(self):
        maybe_direct = {"domain": ["geosite:category-ru"], "outboundTag": "direct"}
        always_proxy = {"network": "tcp", "outboundTag": "vpn"}
        self.assertEqual(self.evaluate([maybe_direct, always_proxy]), "unknown")
        self.assertEqual(self.evaluate([always_proxy, maybe_direct]), "proxy")
        self.assertEqual(self.evaluate([dict(maybe_direct, network="udp")]), "proxy")
        self.assertEqual(self.evaluate([dict(maybe_direct, outboundTag="vpn")]), "proxy")
        self.assertEqual(self.evaluate([{"domain": ["full:" + HOST], "balancerTag": "pool"}]), "unknown")

    def test_string_lists_and_negative_cidr_sets(self):
        domain = {"domains": "full:example.com,full:" + HOST, "outboundTag": "direct"}
        self.assertEqual(self.evaluate([domain]), "direct")
        rule = {"ip": "!192.0.2.0/24,!198.51.100.0/24", "outboundTag": "direct"}
        self.assertEqual(self.evaluate([rule], ips=(IP,)), "proxy")
        self.assertEqual(self.evaluate([rule], ips=(IP6,)), "proxy")
        self.assertEqual(self.evaluate([rule], ips=(ipaddress.ip_address("203.0.113.7"),)), "direct")

    def test_geosite_and_geoip_fixtures(self):
        attrs = field(3, field(1, b"telemetry") + field(2, 1))
        telemetry = field(1, 2) + field(2, b"openai.com") + attrs
        other = field(1, 3) + field(2, b"chatgpt.com")
        site = field(1, field(1, b"AI") + field(2, telemetry) + field(2, other))
        cidr = field(1, IP6.packed) + field(2, 32)
        ipv4 = field(1, ipaddress.ip_address("198.51.100.0").packed) + field(2, 24)
        addresses = field(1, field(1, b"RU") + field(2, cidr) + field(2, ipv4))
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "geosite.dat").write_bytes(site)
            (root / "provider.dat").write_bytes(site)
            (root / "geoip.dat").write_bytes(addresses)
            data = GeoData(root)
            self.assertEqual(self.evaluate([{"domain": ["geosite:ai@telemetry"], "outboundTag": "direct"}],
                                           data=data), "direct")
            self.assertEqual(self.evaluate([{"domain": ["geosite:ai@!telemetry"], "outboundTag": "direct"}],
                                           host="chatgpt.com", data=data), "proxy")
            self.assertEqual(self.evaluate([{"domain": ["ext:provider.dat:ai"], "outboundTag": "direct"}],
                                           data=data), "direct")
            self.assertEqual(self.evaluate([{"ip": ["geoip:ru"], "outboundTag": "direct"}],
                                           host="", ips=(IP6,), data=data), "direct")
            self.assertEqual(self.evaluate([{"ip": ["geoip:!ru"], "outboundTag": "direct"}],
                                           host="", ips=(IP,), data=data), "direct")
            self.assertEqual(self.evaluate([{"ip": ["geoip:ru"], "outboundTag": "direct"}],
                                           host="", ips=(IP,), data=data), "proxy")
            (root / "invalid.dat").write_bytes(b"\x0a\xff")
            self.assertEqual(self.evaluate([{"domain": ["ext:invalid.dat:ai"], "outboundTag": "direct"}],
                                           data=data), "unknown")

    def test_chain_and_default_blackhole(self):
        self.assertEqual(AUDIT["outbound_status"]({"protocol": "freedom", "proxySettings": {"tag": "vpn"}}), "unknown")
        target = Target(HOST, (), "tcp", 443, "tls", "tun")
        self.assertEqual(AUDIT["route"](target, {}, [{"protocol": "blackhole"}], GeoData(None), None)[0], "blocked")

    def test_audit_host_uses_original_ip_when_sniffing_is_route_only(self):
        config = {
            "outbounds": OUTBOUNDS,
            "dns": {"hosts": {HOST: str(IP)}},
            "inbounds": [{"tag": "tun", "protocol": "tun", "sniffing": {
                "enabled": True, "destOverride": ["tls"], "routeOnly": True,
            }}],
            "routing": {"domainStrategy": "IPIfNonMatch", "rules": [{
                "domain": ["full:" + HOST], "ip": ["192.0.2.0/24"],
                "protocol": ["tls"], "outboundTag": "direct",
            }, {"domain": ["full:" + HOST], "outboundTag": "vpn"}]},
        }
        status, _, why = AUDIT["audit_host"](HOST, config, GeoData(None))
        self.assertEqual(status, "direct")
        self.assertIn("sniffed domain + IP", why)
        config["inbounds"][0]["sniffing"]["routeOnly"] = False
        self.assertEqual(AUDIT["audit_host"](HOST, config, GeoData(None))[0], "proxy")

    def test_static_dns_combines_overlapping_rules_and_preserves_uncertainty(self):
        hosts = {HOST: str(IP), "domain:openai.com": [str(IP), str(IP6)]}
        lookup = AUDIT["known_addresses"]
        self.assertEqual(lookup(HOST, {"hosts": hosts}, GeoData(None)), (IP, IP6))
        self.assertIsNone(lookup(HOST, {"hosts": hosts | {"geosite:ai": str(IP6)}}, GeoData(None)))
        self.assertIsNone(lookup(HOST, {"hosts": {HOST: "dns-alias.example"}}, GeoData(None)))

    def test_audit_reports_real_and_unknown_routes_separately_without_ai_dns(self):
        config = {
            "outbounds": OUTBOUNDS,
            "routing": {
                "domainStrategy": "IPIfNonMatch",
                "rules": [
                    {"domain": ["full:" + HOST], "outboundTag": "direct"},
                    {"ip": ["geoip:ru"], "outboundTag": "direct"},
                ],
            },
        }
        request = {
            "tun": {"includeAllNetworks": True, "tunIPv4": "198.18.0.1"},
            "metadataJson": json.dumps({"profile": {"type": "Remnawave"}}),
            "coreInvokeText": json.dumps({"payload": {"xrayJson": json.dumps(config)}}),
        }
        audit = AUDIT["audit"]
        with patch.dict(audit.__globals__, {"tunnel_request": lambda: (request, None), "load_ru": lambda: []}):
            with patch.object(AUDIT["socket"], "getaddrinfo", side_effect=AssertionError("unexpected DNS query")):
                result = audit()
        self.assertFalse(result["ok"])
        self.assertTrue(result["provider_routing"])
        by_host = {row["host"]: row for row in result["ai_routes"]}
        self.assertEqual(by_host[HOST]["status"], "direct")
        self.assertTrue(by_host[HOST]["direct"])
        self.assertEqual(by_host["files.oaiusercontent.com"]["status"], "unknown")
        self.assertFalse(by_host["files.oaiusercontent.com"]["direct"])
        self.assertTrue(any("AI routing unverified" in warning for warning in result["warnings"]))

    def test_unreadable_active_config_has_error_result(self):
        audit = AUDIT["audit"]
        with patch.dict(audit.__globals__, {"tunnel_request": lambda: ({"coreInvokeText": "{}"}, None)}):
            self.assertEqual(audit()["error"], "could not parse the active Xray config")


if __name__ == "__main__":
    unittest.main()
