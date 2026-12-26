$script:JwglRoot = 'https://bksjw.jisu.edu.cn'
$script:LoginPath = '/jwglxt/xtgl/login_slogin.html'
$script:HomePath = '/jwglxt/xtgl/index_initMenu.html?jsdm=js&echarts=1'

function Get-JwglSemesterCredential {
    # Only the workspace account file, never a recursive search through historical copies.
    foreach ($start in $PWD.Path, $PSScriptRoot) {
        $dir = [IO.DirectoryInfo]::new($start)
        while ($dir) {
            $path = Join-Path $dir.FullName '教务系统与学习通账号.txt'
            if ([IO.File]::Exists($path)) {
                $section = $false
                $account = $secret = $null
                foreach ($line in [IO.File]::ReadLines($path, [Text.Encoding]::UTF8)) {
                    if ($line.Trim() -eq '教务系统') { $section = $true; continue }
                    if (!$section -or !$line.Trim()) { continue }
                    if ($line -match '^\s*账号\s*[:：](.+)$') { $account = $Matches[1].Trim() }
                    elseif ($line -match '^\s*密码\s*[:：](.+)$') { $secret = $Matches[1] }
                    else { break }
                }
                if (!$account -or !$secret) { throw '学期账号文件的教务系统信息不完整。' }
                return [pscredential]::new($account,(ConvertTo-SecureString $secret -AsPlainText -Force))
            }
            if (Test-Path -LiteralPath (Join-Path $dir.FullName '.git')) { break }
            $dir = $dir.Parent
        }
    }
}

function Invoke-JwglRequest {
    param([string]$Path, [object]$Body, [string]$Referer, [switch]$Binary, [switch]$Multipart)
    if ($Path -notmatch '^/jwglxt/(?!/)' -or $Path.Contains('\')) { throw 'Invalid school request path.' }
    $method = if ($null -eq $Body) { [Net.Http.HttpMethod]::Get } else { [Net.Http.HttpMethod]::Post }
    $request = [Net.Http.HttpRequestMessage]::new($method, $script:JwglRoot + $Path)
    if ($Referer) { $request.Headers.Referrer = [uri]($script:JwglRoot + $Referer) }
    if ($null -ne $Body) {
        if ($Multipart) {
            $request.Content = [Net.Http.MultipartFormDataContent]::new()
            foreach ($entry in $Body.GetEnumerator()) {
                $request.Content.Add([Net.Http.StringContent]::new([string]$entry.Value,[Text.Encoding]::UTF8), [string]$entry.Key)
            }
        } else {
            if ($Body -is [System.Collections.IDictionary]) {
                $Body = ($Body.GetEnumerator() | ForEach-Object {
                    [uri]::EscapeDataString([string]$_.Key) + '=' + [uri]::EscapeDataString([string]$_.Value)
                }) -join '&'
            }
            $request.Content = [Net.Http.StringContent]::new($Body, [Text.Encoding]::UTF8, 'application/x-www-form-urlencoded')
        }
        $request.Headers.Add('Origin', $script:JwglRoot)
        if ($Path -ne $script:LoginPath) { $request.Headers.Add('X-Requested-With', 'XMLHttpRequest') }
    }
    $response = $null
    try {
        $response = $script:JwglSession.Send($request)
        $status = [int]$response.StatusCode
        $mediaType = [string]$response.Content.Headers.ContentType
        $disposition = $response.Content.Headers.ContentDisposition
        $location = $response.Headers.Location
        $content = $null
        $bytes = $null
        if ($Binary) { $bytes = $response.Content.ReadAsByteArrayAsync().GetAwaiter().GetResult() }
        else { $content = $response.Content.ReadAsStringAsync().GetAwaiter().GetResult() }
    } catch {
        throw '教务系统 HTTP 请求失败。请检查网络与服务器状态。'
    } finally {
        if ($null -ne $response) { $response.Dispose() }
        $request.Dispose()
    }
    if ($status -ge 400) { throw "教务系统返回 HTTP $status。" }
    return [pscustomobject]@{ StatusCode = $status; Content = $content; Bytes = $bytes; ContentType = $mediaType; Disposition = $disposition; Location = $location }
}

function Connect-Jwgl {
    param([string]$User, [securestring]$Password)

    $handler = [Net.Http.HttpClientHandler]::new()
    $handler.AutomaticDecompression = [Net.DecompressionMethods]::GZip -bor
        [Net.DecompressionMethods]::Deflate -bor [Net.DecompressionMethods]::Brotli
    $handler.AllowAutoRedirect = $false
    $script:JwglSession = [Net.Http.HttpClient]::new($handler)
    $script:JwglSession.Timeout = [TimeSpan]::FromSeconds(20)
    $script:JwglSession.DefaultRequestHeaders.UserAgent.ParseAdd('JISU-JWGL-CLI/1.0')
    $login = Invoke-JwglRequest $script:LoginPath
    if ([int]$login.StatusCode -ne 200) { throw '学校登录入口发生跳转，无法确认认证流程。' }
    if ($login.Content -match '(?is)<input\b[^>]*\bname=["'']yzm["'']') { throw '系统要求完成验证码，命令已停止。' }
    $token = [regex]::Match($login.Content, '(?is)<input\b[^>]*\bname="csrftoken"[^>]*\bvalue="([^"]+)"')
    if (!$token.Success) { throw '学校登录表单缺少可识别的认证字段。' }

    $millis = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
    $key = (Invoke-JwglRequest "/jwglxt/xtgl/login_getPublicKey.html?time=$millis" -Referer $script:LoginPath).Content | ConvertFrom-Json
    if (!$key.modulus -or !$key.exponent) { throw '系统没有返回登录公钥。' }
    $rsa = [Security.Cryptography.RSA]::Create()
    $clear = [Text.Encoding]::UTF8.GetBytes(([pscredential]::new($User, $Password)).GetNetworkCredential().Password)
    try {
        $parameters = [Security.Cryptography.RSAParameters]::new()
        $parameters.Modulus = [Convert]::FromBase64String($key.modulus)
        if ($parameters.Modulus[0] -eq 0) { $parameters.Modulus = [byte[]]$parameters.Modulus[1..($parameters.Modulus.Length-1)] }
        $parameters.Exponent = [Convert]::FromBase64String($key.exponent)
        $rsa.ImportParameters($parameters)
        $cipher = [Convert]::ToBase64String($rsa.Encrypt($clear, [Security.Cryptography.RSAEncryptionPadding]::Pkcs1))
    } finally {
        [Array]::Clear($clear, 0, $clear.Length)
        $rsa.Dispose()
    }

    $form = 'csrftoken=' + [Uri]::EscapeDataString($token.Groups[1].Value) + '&language=zh_CN&ydType=&yhm=' +
        [Uri]::EscapeDataString($User) + '&mm=' + [Uri]::EscapeDataString($cipher) + '&mm=' + [Uri]::EscapeDataString($cipher)
    $result = Invoke-JwglRequest $script:LoginPath -Body $form -Referer $script:LoginPath
    $teacherPage = Invoke-JwglRequest $script:HomePath
    if ([int]$teacherPage.StatusCode -ne 200 -or $teacherPage.Content -notmatch '信息查询' -or $teacherPage.Content -notmatch '教师') {
        $tip = [regex]::Match($result.Content, '(?is)<[^>]+\bid=["'']tips["''][^>]*>(.*?)</(?:p|div|span)>')
        $message = [Net.WebUtility]::HtmlDecode(($tip.Groups[1].Value -replace '<[^>]+>', ' ')).Trim()
        if ($message -match '密码|验证码|锁定|认证|验证') { throw "学校未建立教师会话。$message" }
        throw "学校未建立教师会话（登录响应 HTTP $($result.StatusCode)，主页响应 HTTP $($teacherPage.StatusCode)）。命令没有重试。"
    }
    return $teacherPage
}
