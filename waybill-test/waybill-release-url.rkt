#lang racket/base

(module+ test
  (require rackunit waybill/release-url)
  (define base "https://example.com/releases/v1.2.3/manifest.json")
  (check-equal? (release-sibling-url base "app-x64.tar.gz.sha256")
                "https://example.com/releases/v1.2.3/app-x64.tar.gz.sha256")
  (check-equal? (release-sibling-url "https://example.com:8443/manifest.json?token=secret#anchor"
                                    "signature.ed25519")
                "https://example.com:8443/signature.ed25519")
  (check-equal? (release-sibling-url "https://example.com/a_b-1~2/feed.json" ".checksums")
                "https://example.com/a_b-1~2/.checksums")
  (for ([bad (in-list (list "" "." ".." "../asset" "a/b" "a\\b"
                            "/root" "//other.example/x" "https://other.example/x"
                            "%2e%2e" "a%2fb" "a?token=x" "a#fragment" "a;b"
                            "a b" "中文" "a\n" #f 42))])
    (check-exn exn:fail:contract? (lambda () (release-sibling-url base bad))))
  (for ([bad (in-list (list "http://example.com/feed.json"
                            "https://user@example.com/feed.json"
                            "https://example.com"
                            "https://example.com/"
                            "https://example.com/releases/"
                            "https://example.com/a//feed.json"
                            "https://example.com/a/../feed.json"
                            "https://example.com/a/./feed.json"
                            "https://example.com/a/%2e%2e/feed.json"
                            "https://example.com/a%2fb/feed.json"
                            "https://example.com/a%5cb/feed.json"
                            "https://example.com/a%252fb/feed.json"
                            "https://example.com/a;x/feed.json"
                            "https://example.com/a\\b/feed.json"
                            "https://example.com/a b/feed.json"
                            "https://example.com:0/feed.json"
                            "https://example.com:65536/feed.json"
                            "feed.json" #f))])
    (check-exn #rx"expected an absolute HTTPS release file URL"
               (lambda () (release-sibling-url bad "asset.sha256"))))
  ;; Invalid URLs must not disclose query credentials through the diagnostic.
  (check-exn (lambda (e)
               (and (exn:fail? e)
                    (not (regexp-match? #rx"secret-token" (exn-message e)))))
             (lambda ()
               (release-sibling-url "http://example.com/feed?token=secret-token" "asset"))))
