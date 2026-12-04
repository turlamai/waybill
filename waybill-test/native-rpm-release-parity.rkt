#lang racket/base
(module+ test
  (require rackunit racket/file racket/port racket/string racket/system
           waybill/packaging/rpm waybill-cli/commands)

  (define builder (find-executable-path "rpmbuild"))
  (define query (find-executable-path "rpm"))
  (when (and builder query)
    (define scratch (make-temporary-file "waybill-native-rpm-~a" 'directory))
    (dynamic-wind
      void
      (lambda ()
        (define root (build-path scratch "payload"))
        (define spec (build-path scratch "fixture.spec"))
        (define artifact (build-path scratch "fixture.rpm"))
        (make-directory root)
        (define (prepare version contents)
          (display-to-file contents (build-path root "version") #:exists 'replace)
          (display-to-file
           (string-append
            "%global _binary_filedigest_algorithm 8\n"
            "Name: waybill-fixture\n"
            "Version: " version "\n"
            "Release: 1\n"
            "Summary: Waybill packaging fixture\n"
            "License: MIT\n"
            "BuildArch: noarch\n"
            "\n%description\nWaybill packaging fixture.\n"
            "\n%install\n"
            "install -D -m 0644 \"%{_topdir}/STAGED/version\" \"%{buildroot}/usr/share/waybill-fixture/version\"\n"
            "\n%files\n/usr/share/waybill-fixture/version\n")
           spec #:exists 'replace))
        (define (metadata format)
          (string-trim
           (with-output-to-string
             (lambda ()
               (unless (system* query "-qp" "--queryformat" format artifact)
                 (error 'native-rpm-test "cannot query generated RPM"))))))
        (define (verify version digest)
          (check-equal? (metadata "%{NAME} %{VERSION} %{RELEASE} %{ARCH}")
                        (string-append "waybill-fixture " version " 1 noarch"))
          (check-equal? (metadata "%{FILEDIGESTALGO}") "8")
          (check-equal?
           (metadata "[%{FILENAMES} %{FILEDIGESTS}\n]")
           (string-append "/usr/share/waybill-fixture/version " digest)))
        (prepare "1.0" "abc")
        (check-equal? (build-rpm! root spec artifact) artifact)
        (verify "1.0" "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        (prepare "1.1" "hello")
        (run-cli (vector "build-rpm" (path->string root) (path->string spec)
                         (path->string artifact)))
        (verify "1.1" "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824")
        (define previous (file->bytes artifact))
        (display-to-file "invalid spec metadata\n" spec #:exists 'replace)
        (check-exn #rx"rpmbuild failed" (lambda () (build-rpm! root spec artifact)))
        (check-equal? (file->bytes artifact) previous)
        (check-equal? (sort (map path->string (directory-list scratch)) string<?)
                      '("fixture.rpm" "fixture.spec" "payload")))
      (lambda () (delete-directory/files scratch)))))
