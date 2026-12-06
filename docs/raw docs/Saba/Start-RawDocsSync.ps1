[CmdletBinding()]
param(
    [switch]$Reconfigure,
    [string]$ConfigPath = (Join-Path $PSScriptRoot 'RawDocsSync.config.json')
)

$ErrorActionPreference = 'Stop'
$AllowedIdentities = @('Maya', 'Sadegh', 'Saba', 'Mahan', 'Alisan')
$PollSeconds = 3
$StableScansRequired = 2
$MaximumFileSizeMB = 100
$script:Config = $null
$script:LogPath = $null

function Write-Log {
    param([string]$Message, [string]$Level = 'INFO')
    $line = '{0} [{1}] {2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Level, $Message
    Write-Host $line
    if ($script:LogPath) { Add-Content -LiteralPath $script:LogPath -Value $line -Encoding UTF8 }
}

function Invoke-Git {
    param([string[]]$GitArgs, [switch]$Quiet)
    # Windows PowerShell 5.1 can turn ordinary native stderr text (for example,
    # "Everything up-to-date") into a terminating error under Stop preference.
    $previousPreference = $ErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        $output = @(& git -C $script:Config.RepositoryPath @GitArgs 2>&1)
        $code = $LASTEXITCODE
    } finally { $ErrorActionPreference = $previousPreference }
    if (-not $Quiet -and $output.Count -gt 0) { $output | ForEach-Object { Write-Log ([string]$_) 'GIT' } }
    return @{ ExitCode = $code; Output = ($output -join [Environment]::NewLine) }
}

function Get-CanonicalPath {
    param([string]$Path)
    return [IO.Path]::GetFullPath((Resolve-Path -LiteralPath $Path).Path).TrimEnd('\', '/')
}

function Test-IsUnderPath {
    param([string]$Path, [string]$Parent)
    $prefix = $Parent.TrimEnd('\', '/') + [IO.Path]::DirectorySeparatorChar
    return $Path.Equals($Parent, [StringComparison]::OrdinalIgnoreCase) -or $Path.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)
}

function New-Configuration {
    Write-Host 'Raw Docs automatic copy and Git push setup'
    Write-Host ('Allowed identity names: ' + ($AllowedIdentities -join ', '))
    do { $identity = Read-Host 'Enter your identity exactly as shown' } until ($AllowedIdentities -ccontains $identity)
    do {
        $sourceInput = Read-Host 'Enter the local folder to watch'
        try { $source = Get-CanonicalPath $sourceInput; $validSource = (Get-Item -LiteralPath $source).PSIsContainer } catch { $validSource = $false }
        if (-not $validSource) { Write-Host 'That folder was not found. Try again.' }
    } until ($validSource)
    do {
        $repoInput = Read-Host 'Enter the path to the existing Git repository clone'
        try { $repo = Get-CanonicalPath $repoInput; $repoValid = (Test-Path -LiteralPath (Join-Path $repo '.git')) } catch { $repoValid = $false }
        if (-not $repoValid) { Write-Host 'That folder must be the root of an existing Git clone. Try again.' }
    } until ($repoValid)

    # Invoke-Git reads the repository path from this variable during first-run setup.
    $script:Config = @{ RepositoryPath = $repo }
    $gitRoot = Invoke-Git -GitArgs @('rev-parse', '--show-toplevel') -Quiet
    if ($gitRoot.ExitCode -ne 0 -or -not ([IO.Path]::GetFullPath($gitRoot.Output.Trim()).TrimEnd('\') -ieq $repo)) { throw 'The selected repository path is not a valid Git working tree root.' }
    $remote = Invoke-Git -GitArgs @('remote', 'get-url', 'origin') -Quiet
    if ($remote.ExitCode -ne 0 -or [string]::IsNullOrWhiteSpace($remote.Output)) { throw 'The repository needs an origin remote configured before setup.' }
    if ($remote.Output -match '://[^/]*@|://[^/]*:.*@') { throw 'The origin URL appears to contain embedded credentials. Replace it with a credential-free URL and use Git Credential Manager.' }

    $targetRelative = 'docs/raw docs/' + $identity
    $targetAbsolute = Join-Path $repo ($targetRelative -replace '/', [IO.Path]::DirectorySeparatorChar)
    if (-not (Test-Path -LiteralPath $targetAbsolute -PathType Container)) {
        throw "The existing repository folder is missing: $targetRelative. Create it in the repository first; this script never creates or modifies another person's folder."
    }
    $targetFull = Get-CanonicalPath $targetAbsolute
    if ((Test-IsUnderPath $source $repo) -or (Test-IsUnderPath $repo $source)) { throw 'Choose a local watch folder outside the repository to avoid scanning repository files or creating a copy loop.' }
    $cfg = [ordered]@{
        Identity = $identity
        SourcePath = $source
        RepositoryPath = $repo
        TargetRelativePath = $targetRelative
        OriginUrl = $remote.Output.Trim()
        PollSeconds = $PollSeconds
        StableScansRequired = $StableScansRequired
        MaximumFileSizeMB = $MaximumFileSizeMB
    }
    $cfg | ConvertTo-Json | Set-Content -LiteralPath $ConfigPath -Encoding UTF8
    return $cfg
}

function Test-EligibleFile {
    param([IO.FileInfo]$File)
    if ($File.Name -match '^(~\$|\.)') { return $false }
    if ($File.Name -match '(?i)(\.tmp|\.temp|\.part|\.partial|\.crdownload|\.download|\.swp|\.lock)$') { return $false }
    if ($File.Length -gt ($script:Config.MaximumFileSizeMB * 1MB)) { return $false }
    return $true
}

function Get-FileSnapshot {
    $items = @{}
    Get-ChildItem -LiteralPath $script:Config.SourcePath -File -Recurse -Force -ErrorAction SilentlyContinue | ForEach-Object {
        if (Test-EligibleFile $_) {
            $relative = $_.FullName.Substring($script:Config.SourcePath.Length).TrimStart('\', '/')
            $relative = $relative -replace '\\', '/'
            if ($relative -and $relative -notmatch '(^|/)\.git(/|$)') {
                $items[$relative] = ('{0}|{1}' -f $_.Length, $_.LastWriteTimeUtc.Ticks)
            }
        }
    }
    return $items
}

function Get-FileSha256 {
    param([string]$Path)
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
}

function Sync-StableFiles {
    param([hashtable]$Snapshot, [hashtable]$Seen, [hashtable]$StableCounts, [hashtable]$Pending)
    $copied = New-Object 'System.Collections.Generic.List[string]'
    foreach ($relative in @($Snapshot.Keys | Sort-Object)) {
        $signature = $Snapshot[$relative]
        if ($Seen.ContainsKey($relative) -and $Seen[$relative] -eq $signature) { continue }
        if ($StableCounts.ContainsKey($relative) -and $StableCounts[$relative].Signature -eq $signature) { $StableCounts[$relative].Count++ }
        else { $StableCounts[$relative] = @{ Signature = $signature; Count = 1 } }
        if ($StableCounts[$relative].Count -lt $script:Config.StableScansRequired) { continue }

        $sourceFile = Join-Path $script:Config.SourcePath ($relative -replace '/', [IO.Path]::DirectorySeparatorChar)
        $sourceItem = Get-Item -LiteralPath $sourceFile -ErrorAction SilentlyContinue
        if (-not $sourceItem -or $sourceItem.PSIsContainer -or ($sourceItem.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            Write-Log "Skipped a missing or linked file: $relative" 'WARN'; continue
        }
        $nowSignature = '{0}|{1}' -f $sourceItem.Length, $sourceItem.LastWriteTimeUtc.Ticks
        if ($nowSignature -ne $signature) { $StableCounts.Remove($relative); continue }

        $destination = Join-Path (Join-Path $script:Config.RepositoryPath ($script:Config.TargetRelativePath -replace '/', [IO.Path]::DirectorySeparatorChar)) ($relative -replace '/', [IO.Path]::DirectorySeparatorChar)
        $targetRoot = Get-CanonicalPath (Join-Path $script:Config.RepositoryPath ($script:Config.TargetRelativePath -replace '/', [IO.Path]::DirectorySeparatorChar))
        $destinationFull = [IO.Path]::GetFullPath($destination)
        if (-not (Test-IsUnderPath $destinationFull $targetRoot)) { Write-Log "Rejected an unsafe relative path: $relative" 'ERROR'; continue }

        $destRelative = $script:Config.TargetRelativePath + '/' + $relative
        $destinationExists = Test-Path -LiteralPath $destination -PathType Leaf
        $sameContent = $false
        if ($destinationExists) {
            try { $sameContent = ((Get-FileSha256 $sourceFile) -eq (Get-FileSha256 $destination)) } catch { $sameContent = $false }
        }
        $dirty = Invoke-Git -GitArgs @('status', '--porcelain', '--untracked-files=all', '--', $destRelative) -Quiet
        if ($dirty.ExitCode -ne 0) { Write-Log 'Could not check the destination folder state.' 'ERROR'; continue }
        if (-not [string]::IsNullOrWhiteSpace($dirty.Output)) {
            if ($sameContent) {
                $Pending[$destRelative] = $true
                $Seen[$relative] = $signature
                Write-Log "Resuming a matching file already copied to the repository: $relative"
            } else {
                Write-Log "Destination file has an uncommitted edit and differs from the source; leaving it untouched: $relative" 'WARN'
            }
            continue
        }

        $parent = Split-Path -Parent $destination
        if (-not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
        if ($sameContent) { $Seen[$relative] = $signature; continue }
        $tempDestination = $destination + '.rawdocssync-' + [Guid]::NewGuid().ToString('N') + '.tmp'
        try {
            Copy-Item -LiteralPath $sourceFile -Destination $tempDestination -ErrorAction Stop
            if ((Get-FileSha256 $sourceFile) -ne (Get-FileSha256 $tempDestination)) { throw 'Copied file did not pass the SHA-256 check.' }
            Move-Item -LiteralPath $tempDestination -Destination $destination -Force
            $copied.Add($destRelative)
            $Pending[$destRelative] = $true
            $Seen[$relative] = $signature
            Write-Log "Copied safely: $relative"
        } catch { Write-Log "Copy will retry for '$relative': $($_.Exception.Message)" 'WARN' }
        finally { if (Test-Path -LiteralPath $tempDestination) { Remove-Item -LiteralPath $tempDestination -Force -ErrorAction SilentlyContinue } }
    }
    return ,$copied.ToArray()
}

function Commit-And-Push {
    param([string[]]$Paths)
    if ($Paths.Count -eq 0 -and $script:NextPushAttempt -and (Get-Date) -lt $script:NextPushAttempt) { return }
    if ($Paths.Count -gt 0) {
        $branch = Invoke-Git -GitArgs @('symbolic-ref', '--quiet', '--short', 'HEAD') -Quiet
        if ($branch.ExitCode -ne 0 -or [string]::IsNullOrWhiteSpace($branch.Output)) { Write-Log 'Detached HEAD detected; no commit was made.' 'ERROR'; return }
        $addArgs = @('--literal-pathspecs', 'add', '--') + $Paths
        $add = Invoke-Git -GitArgs $addArgs
        if ($add.ExitCode -ne 0) { Write-Log 'Could not stage only the copied files; will retry.' 'WARN'; return }
        $message = 'Raw Docs sync: ' + $script:Config.Identity + ' (' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + ')'
        $pathArgs = @('--literal-pathspecs', 'commit', '--only', '-m', $message, '--') + $Paths
        $commit = Invoke-Git -GitArgs $pathArgs
        if ($commit.ExitCode -ne 0) { Write-Log 'Commit did not complete. Files remain local and will be checked again.' 'WARN'; return }
        Write-Log ('Local commit created for ' + $Paths.Count + ' copied file(s).')
        foreach ($path in $Paths) { $script:Pending.Remove($path) }
    }
    $script:NextPushAttempt = (Get-Date).AddSeconds(30)
    $push = Invoke-Git -GitArgs @('push', 'origin', 'HEAD')
    if ($push.ExitCode -eq 0) {
        $head = Invoke-Git -GitArgs @('rev-parse', 'HEAD') -Quiet
        $remoteHead = Invoke-Git -GitArgs @('ls-remote', 'origin', ('refs/heads/' + $branch.Output.Trim())) -Quiet
        $remoteSha = if ($remoteHead.Output) { ($remoteHead.Output.Trim() -split '\s+')[0] } else { '' }
        if ($head.ExitCode -eq 0 -and $remoteHead.ExitCode -eq 0 -and $remoteSha -eq $head.Output.Trim()) { Write-Log ('Verified on GitHub: ' + $remoteSha) }
        else { Write-Log 'Push returned success, but the remote branch could not be verified yet; will check again.' 'WARN' }
    } else { Write-Log 'Push failed or is offline; local commit is kept. Will retry. If the branch moved on GitHub, update the clone manually after stopping this script.' 'WARN' }
}

try {
    if (-not (Get-Command git -ErrorAction SilentlyContinue)) { throw 'Git was not found. Install Git for Windows and configure Git Credential Manager first.' }
    if ((Test-Path -LiteralPath $ConfigPath) -and -not $Reconfigure) {
        $script:Config = Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json
    } else { $script:Config = New-Configuration }
    if ($AllowedIdentities -cnotcontains [string]$script:Config.Identity) { throw 'The configured identity is not on the allowed list.' }
    $script:Config.RepositoryPath = Get-CanonicalPath $script:Config.RepositoryPath
    $script:Config.SourcePath = Get-CanonicalPath $script:Config.SourcePath
    $target = Join-Path $script:Config.RepositoryPath ($script:Config.TargetRelativePath -replace '/', [IO.Path]::DirectorySeparatorChar)
    if (-not (Test-Path -LiteralPath $target -PathType Container)) { throw 'The configured destination folder no longer exists.' }
    if (-not (Test-Path -LiteralPath $script:Config.SourcePath -PathType Container)) { throw 'The configured local watch folder no longer exists.' }
    if ((Test-IsUnderPath $script:Config.SourcePath $script:Config.RepositoryPath) -or (Test-IsUnderPath $script:Config.RepositoryPath $script:Config.SourcePath)) { throw 'The local watch folder must be outside the repository.' }
    $origin = Invoke-Git -GitArgs @('remote', 'get-url', 'origin') -Quiet
    if ($origin.ExitCode -ne 0 -or $origin.Output.Trim() -cne [string]$script:Config.OriginUrl) { throw 'The repository origin changed since setup. Reconfigure and verify the repository.' }

    $lockName = 'RawDocsSync-' + (Get-FileHash -InputStream ([IO.MemoryStream]::new([Text.Encoding]::UTF8.GetBytes($script:Config.RepositoryPath + '|' + $script:Config.Identity))) -Algorithm SHA256).Hash.Substring(0, 24)
    $mutex = New-Object Threading.Mutex($false, $lockName)
    try { $hasLock = $mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $hasLock = $true }
    if (-not $hasLock) { Write-Host 'Another sync process is already running for this person and repository.'; exit 0 }
    $script:LogPath = Join-Path $PSScriptRoot ('RawDocsSync-' + $script:Config.Identity + '.log')
    Write-Log "Watching '$($script:Config.SourcePath)' for $($script:Config.Identity). Press Ctrl+C to stop."
    $seen = @{}
    $stableCounts = @{}
    $script:Pending = @{}
    $script:NextPushAttempt = [DateTime]::MinValue
    while ($true) {
        try {
            $snapshot = Get-FileSnapshot
            foreach ($oldKey in @($stableCounts.Keys)) { if (-not $snapshot.ContainsKey($oldKey)) { $stableCounts.Remove($oldKey) } }
            $null = Sync-StableFiles -Snapshot $snapshot -Seen $seen -StableCounts $stableCounts -Pending $script:Pending
            $changed = @($script:Pending.Keys)
            Commit-And-Push -Paths $changed
        } catch { Write-Log "Sync cycle failed; it will retry: $($_.Exception.Message)" 'ERROR' }
        Start-Sleep -Seconds $script:Config.PollSeconds
    }
} catch {
    Write-Host ('ERROR: ' + $_.Exception.Message) -ForegroundColor Red
    if ($script:LogPath) { Write-Log $_.Exception.Message 'ERROR' }
    exit 1
} finally {
    if ($mutex -and $hasLock) { $mutex.ReleaseMutex(); $mutex.Dispose() }
}
