#lang racket/base
(module+ test
  (require rackunit racket/file racket/path racket/string racket/system
           waybill/packaging/msix waybill-cli/commands)

  (when (equal? (getenv "WAYBILL_REQUIRE_NATIVE_MSIX") "1")
    (define (tool name)
      (or (find-executable-path name)
          (error 'native-msix-test "required tool missing: ~a" name)))
    (define makeappx (tool "MakeAppx.exe"))
    (define powershell (tool "powershell.exe"))
    (define scratch (make-temporary-file "waybill-native-msix-~a" 'directory))
    (dynamic-wind
      void
      (lambda ()
        (define root (build-path scratch "payload"))
        (define assets (build-path root "Assets"))
        (define manifest (build-path root "AppxManifest.xml"))
        (define package (build-path scratch "Fixture Release.msix"))
        (define packages (build-path scratch "packages"))
        (define bundle (build-path scratch "Fixture Release.msixbundle"))
        (define fixture-script (build-path scratch "fixture.ps1"))
        (make-directory* assets)
        (make-directory packages)
        ;; Generate a harmless standalone PE and valid logo assets with
        ;; built-in Windows tooling. Nothing in the package is executed.
        (display-to-file
         #<<PS
param([string]$Root)
$ErrorActionPreference = 'Stop'
$source = Join-Path (Split-Path $Root -Parent) 'Fixture.cs'
Set-Content -LiteralPath $source -Value 'public class Fixture { public static void Main() {} }' -Encoding ASCII
$csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (-not (Test-Path $csc)) { throw '64-bit .NET Framework C# compiler unavailable' }
& $csc /nologo /target:exe /platform:x64 ("/out:" + (Join-Path $Root 'Fixture.exe')) $source
if ($LASTEXITCODE -ne 0) { throw 'Fixture compilation failed' }
Add-Type -AssemblyName System.Drawing
foreach ($item in @(@('StoreLogo.png',50), @('Square44x44Logo.png',44), @('Square150x150Logo.png',150))) {
    $size = [int]$item[1]
    $bitmap = New-Object System.Drawing.Bitmap($size, $size)
    $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
    try {
        $graphics.Clear([System.Drawing.Color]::Navy)
        $bitmap.Save((Join-Path (Join-Path $Root 'Assets') $item[0]), [System.Drawing.Imaging.ImageFormat]::Png)
    } finally {
        $graphics.Dispose()
        $bitmap.Dispose()
    }
}
PS
         fixture-script)
        (unless (system* powershell "-NoProfile" "-NonInteractive"
                         "-ExecutionPolicy" "RemoteSigned" "-File" fixture-script
                         (path->string root))
          (error 'native-msix-test "fixture generation failed"))
        (define (prepare version contents)
          (display-to-file contents (build-path root "version.txt") #:exists 'replace)
          (display-to-file
           (string-append
            "<?xml version=\"1.0\" encoding=\"utf-8\"?>\n"
            "<Package xmlns=\"http://schemas.microsoft.com/appx/manifest/foundation/windows10\""
            " xmlns:uap=\"http://schemas.microsoft.com/appx/manifest/uap/windows10\""
            " xmlns:rescap=\"http://schemas.microsoft.com/appx/manifest/foundation/windows10/restrictedcapabilities\""
            " IgnorableNamespaces=\"uap rescap\">\n"
            "<Identity Name=\"Waybill.Fixture\" Publisher=\"CN=Waybill Fixture\""
            " Version=\"" version "\" ProcessorArchitecture=\"x64\" />\n"
            "<Properties><DisplayName>Waybill Fixture</DisplayName>"
            "<PublisherDisplayName>Waybill Fixture</PublisherDisplayName>"
            "<Logo>Assets\\StoreLogo.png</Logo></Properties>\n"
            "<Dependencies><TargetDeviceFamily Name=\"Windows.Desktop\""
            " MinVersion=\"10.0.17763.0\" MaxVersionTested=\"10.0.19041.0\" /></Dependencies>\n"
            "<Resources><Resource Language=\"en-us\" /></Resources>\n"
            "<Applications><Application Id=\"Fixture\" Executable=\"Fixture.exe\""
            " EntryPoint=\"Windows.FullTrustApplication\">"
            "<uap:VisualElements DisplayName=\"Waybill Fixture\" Description=\"Waybill Fixture\""
            " BackgroundColor=\"transparent\" Square150x150Logo=\"Assets\\Square150x150Logo.png\""
            " Square44x44Logo=\"Assets\\Square44x44Logo.png\" />"
            "</Application></Applications>\n"
            "<Capabilities><rescap:Capability Name=\"runFullTrust\" /></Capabilities>\n"
            "</Package>\n")
           manifest #:exists 'replace))
        (define (unpack! input output)
          (unless (system* makeappx "unpack" "/p" (path->string input)
                           "/d" (path->string output))
            (error 'native-msix-test "MakeAppx unpack failed")))
        (define (verify input version contents output)
          (unpack! input output)
          (define metadata (file->string (build-path output "AppxManifest.xml")))
          (for ([field (in-list (list "Name=\"Waybill.Fixture\""
                                      "Publisher=\"CN=Waybill Fixture\""
                                      (format "Version=\"~a\"" version)
                                      "ProcessorArchitecture=\"x64\""))])
            (check-true (string-contains? metadata field)))
          (check-equal? (file->string (build-path output "version.txt")) contents)
          (check-equal? (file->bytes (build-path output "Fixture.exe"))
                        (file->bytes (build-path root "Fixture.exe"))))
        (prepare "1.0.0.0" "first payload")
        (check-equal? (build-msix! root package #:makeappx makeappx) package)
        (verify package "1.0.0.0" "first payload" (build-path scratch "v1"))
        (prepare "1.1.0.0" "second payload")
        (run-cli (vector "build-msix" (path->string root) (path->string package)))
        (verify package "1.1.0.0" "second payload" (build-path scratch "v2"))
        ;; A single-architecture bundle must preserve the package contents.
        (copy-file package (build-path packages "Fixture_x64.msix"))
        (run-cli (vector "build-msix-bundle" (path->string packages) (path->string bundle)))
        (define expanded (build-path scratch "bundle"))
        (unless (system* makeappx "unbundle" "/p" (path->string bundle)
                         "/d" (path->string expanded))
          (error 'native-msix-test "MakeAppx unbundle failed"))
        (define embedded
          (find-files (lambda (p)
                        (and (file-exists? p)
                             (regexp-match? #px"(?i:[.](msix|appx)$)" (path->string p))))
                      expanded))
        (unless (= (length embedded) 1)
          (error 'native-msix-test "expected one embedded package"))
        (verify (car embedded) "1.1.0.0" "second payload" (build-path scratch "bundled-payload"))
        (define previous (file->bytes package))
        (display-to-file "<invalid" manifest #:exists 'replace)
        (check-exn #rx"MakeAppx pack failed"
                   (lambda () (build-msix! root package #:makeappx makeappx)))
        (check-equal? (file->bytes package) previous)
        (check-false
         (for/or ([entry (in-list (directory-list scratch))])
           (string-prefix? (path->string entry) "waybill-msix-"))))
      (lambda () (delete-directory/files scratch)))))
