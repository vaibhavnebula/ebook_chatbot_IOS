//import WebKit
//import UIKit
//
//class MermaidRenderer: NSObject, WKNavigationDelegate {
//
//    private var completion: ((UIImage?) -> Void)?
//
//    func render(mermaidCode: String, completion: @escaping (UIImage?) -> Void) {
//        print("MermaidRenderer started")
//        self.completion = completion
//
//        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 400, height: 400))
//        webView.navigationDelegate = self
//        print(Bundle.main.path(forResource: "mermaid.min", ofType: "js") ?? "mermaid.js NOT FOUND")
//        let html = """
//        <!DOCTYPE html>
//        <html>
//        <head>
//        <script src="mermaid.min.js"></script>
//        <script>
//        mermaid.initialize({startOnLoad:true});
//        </script>
//        </head>
//        <body>
//        <div class="mermaid">
//        \(mermaidCode)
//        </div>
//        </body>
//        </html>
//        """
//
//        webView.loadHTMLString(html, baseURL: Bundle.main.bundleURL)
//
//        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
//
//            let size = webView.scrollView.contentSize
//            
//            print("WebView size:", webView.scrollView.contentSize)
//
//            UIGraphicsBeginImageContextWithOptions(size, false, 0)
//
//            webView.drawHierarchy(
//                in: CGRect(origin: .zero, size: size),
//                afterScreenUpdates: true
//            )
//
//            let image = UIGraphicsGetImageFromCurrentImageContext()
//            UIGraphicsEndImageContext()
//
//            completion(image)
//        }
//    }
//}

import WebKit
import UIKit

class MermaidRenderer: NSObject, WKNavigationDelegate {
    
    private var completion: ((UIImage?) -> Void)?
    private var webView: WKWebView?
    
    func render(mermaidCode: String, completion: @escaping (UIImage?) -> Void) {
        print("MermaidRenderer started")
        self.completion = completion
        
        // Use fixed size for consistent rendering
        let config = WKWebViewConfiguration()
        webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 600, height: 400), configuration: config)
        webView?.navigationDelegate = self
        webView?.isHidden = true
        
        // Use CDN for mermaid.js (more reliable)
        let html = """
        <!DOCTYPE html>
        <html>
        <head>
        <meta name="viewport" content="width=device-width, initial-scale=1.0">
        <style>
            body { margin: 0; padding: 20px; background: white; font-family: sans-serif; }
            .mermaid { display: flex; justify-content: center; }
            #container { min-height: 200px; }
        </style>
        </head>
        <body>
        <div id="container" class="mermaid">\(mermaidCode)</div>

        <script>
        function initMermaid() {
            try {
                mermaid.initialize({ 
                    startOnLoad: false,
                    theme: 'default',
                    securityLevel: 'loose',
                    fontFamily: 'sans-serif'
                });
                
                mermaid.render('diagram-' + Date.now(), document.querySelector('.mermaid').textContent)
                    .then(result => {
                        document.querySelector('.mermaid').innerHTML = result.svg;
                        document.body.setAttribute('data-ready', 'true');
                        console.log("✅ Diagram rendered");
                    })
                    .catch(err => {
                        console.error("❌ Render error:", err);
                        document.body.setAttribute('data-error', err.message);
                    });
            } catch (e) {
                console.error("❌ Init error:", e);
                document.body.setAttribute('data-error', e.message);
            }
        }

        // Dynamically load mermaid.min.js from bundle
        (function() {
            if (typeof mermaid !== 'undefined') {
                // Already loaded (cache?)
                initMermaid();
                return;
            }
            
            const script = document.createElement('script');
            script.src = 'mermaid.min.js';  // Resolved via baseURL
            script.onload = function() {
                console.log("✅ Mermaid script loaded");
                initMermaid();
            };
            script.onerror = function(e) {
                console.error("❌ Failed to load mermaid.min.js", e);
                document.getElementById('container').innerHTML = 
                    '<p style="color:red">❌ Mermaid library not found. Check bundle.</p>';
                document.body.setAttribute('data-error', 'script-load-failed');
            };
            document.head.appendChild(script);
        })();
        </script>
        </body>
        </html>
        """

        // Load with baseURL pointing to mermaid.min.js directory
        guard let resourceURL = Bundle.main.url(
            forResource: "mermaid.min",
            withExtension: "js"
        )?.deletingLastPathComponent() else {
            print("❌ Could not find mermaid.min.js in bundle")
            return
        }

        webView?.loadHTMLString(html, baseURL: resourceURL)
    }
    
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        print("WebView finished loading, waiting for render...")
        checkRenderComplete(webView, attempts: 0)
    }
    
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        print("WebView failed: \(error)")
        completion?(nil)
    }
    
    private func checkRenderComplete(_ webView: WKWebView, attempts: Int) {
        guard attempts < 50 else {
            print("⏱️ Render timeout")
            completion?(nil)
            return
        }
        
        // Check for success
        webView.evaluateJavaScript("document.body.getAttribute('data-ready')") { [weak self] result, error in
            if let ready = result as? String, ready == "true" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    self?.captureWebView(webView)
                }
                return
            }
            
            // Check for error
            webView.evaluateJavaScript("document.body.getAttribute('data-error')") { errResult, _ in
                if let errorMsg = errResult as? String {
                    print("❌ Mermaid error: \(errorMsg)")
                    self?.completion?(nil)
                    return
                }
                
                // Keep polling
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    self?.checkRenderComplete(webView, attempts: attempts + 1)
                }
            }
        }
    }
    
    private func captureWebView(_ webView: WKWebView) {
        // Create a configuration for the screenshot
        let config = WKSnapshotConfiguration()
        config.rect = webView.scrollView.contentSize.width > 0
            ? CGRect(origin: .zero, size: webView.scrollView.contentSize)
            : webView.bounds
        
        webView.takeSnapshot(with: config) { [weak self] image, error in
            if let error = error {
                print("Snapshot error: \(error)")
                self?.completion?(nil)
                return
            }
            print("Mermaid diagram captured successfully")
            self?.completion?(image)
        }
    }
}
