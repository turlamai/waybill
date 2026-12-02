#lang racket/base
(module+ test
  (require rackunit waybill/channel)
  (for ([channel '(stable beta dev)])
    (check-true (valid-update-channel? channel))
    (check-true (channel-accepts-version? channel "1.2.3"))
    (check-true (channel-accepts-version? channel "1.2.3+beta")))
  (check-false (valid-update-channel? 'nightly))
  (check-false (valid-update-channel? "beta"))
  (for ([version '("1.2.3-beta.1" "1.2.3-BETA" "1.2.3-alpha.beta.2"
                   "1.2.3-beta-test")])
    (check-false (channel-accepts-version? 'stable version))
    (check-true (channel-accepts-version? 'beta version))
    (check-true (channel-accepts-version? 'dev version)))
  (for ([version '("1.2.3-alpha" "1.2.3-rc.1" "1.2.3-betatest"
                   "1.2.3-alpha+beta")])
    (check-false (channel-accepts-version? 'stable version))
    (check-false (channel-accepts-version? 'beta version))
    (check-true (channel-accepts-version? 'dev version)))
  (check-exn exn:fail:contract?
             (lambda () (channel-accepts-version? 'nightly "1.2.3")))
  (check-exn exn:fail:contract?
             (lambda () (channel-accepts-version? 'stable "1.2"))))
