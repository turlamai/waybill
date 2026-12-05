#lang racket/base
(module+ test
  (require rackunit racket/file racket/path racket/port racket/string racket/system
           waybill/packaging/msi waybill/packaging/identity waybill-cli/commands)

  ;; WiX and matching extensions are explicitly provisioned by the native job.
  (when (equal? (getenv "WAYBILL_REQUIRE_NATIVE_MSI") "1")
    (define wix (or (find-executable-path "wix")
                    (error 'native-msi-test "WiX is required")))
    (define powershell (or (find-executable-path "powershell.exe")
                           (error 'native-msi-test "Windows PowerShell is required")))
    (define scratch (make-temporary-file "waybill-native-msi-~a" 'directory))
    (dynamic-wind
      void
      (lambda ()
        (define source (build-path scratch "fixture.wxs"))
        (define payload (build-path scratch "version.txt"))
        (define artifact (build-path scratch "Fixture Setup.msi"))
        (define inspector (build-path scratch "inspect.ps1"))
        (define upgrade-code (check-upgrade-code 'native-msi-test
                                                 (glaze-legacy-upgrade-code "com.waybill.fixture")))
        (define (prepare version content)
          (display-to-file content payload #:exists 'replace)
          (display-to-file
           (string-append
            "<Wix xmlns=\"http://wixtoolset.org/schemas/v4/wxs\">\n"
            "  <Package Name=\"Waybill Fixture\" Manufacturer=\"Waybill\" Version=\"" version
            "\" UpgradeCode=\"" upgrade-code "\" Language=\"1033\" Scope=\"perMachine\">\n"
            "    <MajorUpgrade DowngradeErrorMessage=\"A newer version is installed.\" />\n"
            "    <MediaTemplate EmbedCab=\"yes\" />\n"
            "    <StandardDirectory Id=\"ProgramFiles64Folder\">\n"
            "      <Directory Id=\"INSTALLFOLDER\" Name=\"WaybillFixture\">\n"
            "        <Component Id=\"FixtureComponent\" Guid=\"{E1D9B783-FCCC-415D-9865-724AAFAF3347}\">\n"
            "          <File Id=\"FixtureFile\" Source=\"version.txt\" KeyPath=\"yes\" />\n"
            "        </Component>\n"
            "      </Directory>\n"
            "    </StandardDirectory>\n"
            "    <Feature Id=\"Main\" Title=\"Waybill Fixture\" Level=\"1\">\n"
            "      <ComponentRef Id=\"FixtureComponent\" />\n"
            "    </Feature>\n"
            "  </Package>\n"
            "</Wix>\n")
           source #:exists 'replace))
        ;; Use Windows Installer's read-only database API in a separate
        ;; process, so COM handles cannot block replacing the test artifact.
        (display-to-file
         #<<PS
param([string]$PackagePath)
$ErrorActionPreference = 'Stop'
$installer = New-Object -ComObject WindowsInstaller.Installer
$db = $installer.GetType().InvokeMember('OpenDatabase', 'InvokeMethod', $null, $installer, @($PackagePath, 0))
function Read-Property([string]$name) {
    $sql = 'SELECT Value FROM Property WHERE Property = ''' + $name + ''''
    $view = $db.GetType().InvokeMember('OpenView', 'InvokeMethod', $null, $db, @($sql))
    try {
        $null = $view.GetType().InvokeMember('Execute', 'InvokeMethod', $null, $view, $null)
        $record = $view.GetType().InvokeMember('Fetch', 'InvokeMethod', $null, $view, $null)
        if ($null -eq $record) { throw "Missing property: $name" }
        $record.GetType().InvokeMember('StringData', 'GetProperty', $null, $record, @(1))
    } finally {
        $null = $view.GetType().InvokeMember('Close', 'InvokeMethod', $null, $view, $null)
    }
}
Read-Property 'UpgradeCode'
Read-Property 'ProductVersion'
Read-Property 'ProductCode'
$view = $db.GetType().InvokeMember('OpenView', 'InvokeMethod', $null, $db, @('SELECT FileSize FROM File'))
try {
    $null = $view.GetType().InvokeMember('Execute', 'InvokeMethod', $null, $view, $null)
    $record = $view.GetType().InvokeMember('Fetch', 'InvokeMethod', $null, $view, $null)
    if ($null -eq $record) { throw 'Missing File row' }
    $record.GetType().InvokeMember('IntegerData', 'GetProperty', $null, $record, @(1))
    if ($null -ne $view.GetType().InvokeMember('Fetch', 'InvokeMethod', $null, $view, $null)) {
        throw 'Unexpected extra payload'
    }
} finally {
    $null = $view.GetType().InvokeMember('Close', 'InvokeMethod', $null, $view, $null)
}
PS
         inspector)
        (define (verify version size)
          (define output
            (with-output-to-string
              (lambda ()
                (unless (system* powershell "-NoProfile" "-NonInteractive"
                                 "-ExecutionPolicy" "RemoteSigned" "-File" inspector
                                 (path->string artifact))
                  (error 'native-msi-test "MSI inspection failed")))))
          (define rows (string-split (string-trim output) #px"\r?\n"))
          (unless (= (length rows) 4)
            (error 'native-msi-test "unexpected inspection rows: ~s" rows))
          (check-equal? (check-upgrade-code 'native-msi-test (car rows)) upgrade-code)
          (check-equal? (cadr rows) version)
          (check-equal? (string->number (list-ref rows 3)) size)
          (check-upgrade-code 'native-msi-test (caddr rows)))
        (parameterize ([current-directory scratch])
          (prepare "1.0.0" "first")
          (check-equal? (build-msi! source artifact #:architecture "x64" #:wix wix)
                        artifact)
          (define product-v1 (verify "1.0.0" 5))
          (prepare "1.1.0" "second payload")
          (run-cli (vector "build-msi" (path->string source) (path->string artifact) "x64"))
          (define product-v2 (verify "1.1.0" 14))
          (check-not-equal? product-v1 product-v2)
          (define previous (file->bytes artifact))
          (display-to-file "<invalid" source #:exists 'replace)
          (check-exn #rx"WiX build failed"
                     (lambda () (build-msi! source artifact #:architecture "x64" #:wix wix)))
          (check-equal? (file->bytes artifact) previous)
          (check-equal? (sort (map path->string (directory-list scratch)) string<?)
                        '("Fixture Setup.msi" "fixture.wxs" "inspect.ps1" "version.txt"))))
      (lambda () (delete-directory/files scratch)))))
