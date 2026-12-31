# Il servizio in una macchina virtuale: risponde, conserva le preferenze, non ha rete.
{
  testers,
  runCommand,
  python3,
  rizzo-pii,
  module,
}:

let
  scansione = runCommand "scansione.pdf" {
    nativeBuildInputs = [ (python3.withPackages rizzo-pii.pythonDeps) ];
  } "python ${rizzo-pii}/share/rizzo-pii/make_scanned_pdf.py $out";
in

testers.runNixOSTest {
  name = "rizzo-pii-module";

  nodes.machine =
    { pkgs, ... }:
    {
      imports = [ module ];
      services.rizzo-pii.enable = true;
      environment.systemPackages = [ pkgs.jq ];
      virtualisation = {
        memorySize = 4096;
        cores = 2;
      };
    };

  testScript = ''
    import json

    machine.wait_for_unit("rizzo-pii.service")
    machine.wait_for_open_port(5005)

    # la richiesta resta in coda sul socket finche' il modello non e' caricato
    health = json.loads(machine.succeed("curl -fsS --max-time 600 http://127.0.0.1:5005/health"))
    assert health["backend"] == "onnx", health
    assert health["ocr"]["available"], health

    with subtest("il testo esce senza i valori"):
        out = machine.succeed(
            "curl -fsS --max-time 600 http://127.0.0.1:5005/analyze"
            " -H 'Content-Type: application/json'"
            " -d '{\"text\": \"Mario Rossi, CF RSSMRA85M01H501Q\"}' | jq -r .anonymized_text"
        )
        assert "[" in out and "Rossi" not in out and "RSSMRA85M01H501Q" not in out, out

    with subtest("una scansione passa dall'OCR con le restrizioni del servizio"):
        machine.succeed(
            "curl -fsS --max-time 900 -F file=@${scansione} -o /tmp/out.pdf http://127.0.0.1:5005/pdf"
        )
        out = machine.succeed(
            "curl -fsS --max-time 900 -F file=@/tmp/out.pdf http://127.0.0.1:5005/preview"
        )
        assert "FULLNAME_1" in out and "RSSMRA85H12F839X" not in out, out

    with subtest("le preferenze restano dopo un riavvio"):
        machine.succeed(
            "curl -fsS http://127.0.0.1:5005/settings -H 'Content-Type: application/json'"
            " -d '{\"excluded_tags\": [\"AGE\"]}'"
        )
        machine.succeed("systemctl restart rizzo-pii.service")
        health = json.loads(
            machine.succeed("curl -fsS --max-time 600 http://127.0.0.1:5005/health")
        )
        assert health["excluded_tags"] == ["AGE"], health

    with subtest("nessuna rete dentro il servizio"):
        pid = machine.succeed("systemctl show -P MainPID rizzo-pii.service").strip()
        links = json.loads(machine.succeed(f"nsenter -t {pid} -n ip -j link"))
        assert [link["ifname"] for link in links] == ["lo"], links
        routes = json.loads(machine.succeed(f"nsenter -t {pid} -n ip -j route"))
        assert routes == [], routes

    print(machine.succeed("systemd-analyze security rizzo-pii.service --no-pager | tail -1"))
  '';
}
