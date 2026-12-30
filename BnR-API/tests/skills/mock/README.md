# Mock API for the skill tests

`bin/curl` replaces the real curl on `PATH`. It answers from `routes.tsv` and `fixtures/`, writes every request to
`$MOCK_LOG` (method, URL, headers, body) and never touches the network. `kubectl`, `helm` and `tridentctl-protect`
always fail with "cannot connect to the cluster".

A case can add `routes.case.tsv` (tried first) and its own `fixtures/` folder. State flags (columns 5 and 6) let a
POST change what the next GET returns, so a script that waits for a new credential finds it.
`MOCK_TLS_HOST` makes a host fail with curl error 60 unless the call has `--cacert` or `-k`: this checks that
`CURL_OPTS` reaches every call.
