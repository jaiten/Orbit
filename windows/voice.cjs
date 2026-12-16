// Voice capture's listener, run outside the window: the Mac's speech recogniser (macos/Speech, a helper in the
// app bundle) or Windows' own (a PowerShell script on the Windows.Media.SpeechRecognition API). Both listen
// until paused or stopped and report, one JSON object a line: what was heard so far, the sound level, whether
// listening, or a problem in plain words. ORBIT_VOICE_SCRIPT plays words as if heard, for tests.
const path = require("node:path");
const fs = require("node:fs");
const { spawn } = require("node:child_process");

const WINDOWS_SCRIPT = String.raw`
$ErrorActionPreference = 'Stop'
function Emit($o) { [Console]::Out.WriteLine(($o | ConvertTo-Json -Compress)); [Console]::Out.Flush() }
try {
  Add-Type -AssemblyName System.Runtime.WindowsRuntime
  $null = [Windows.Media.SpeechRecognition.SpeechRecognizer, Windows.Media.SpeechRecognition, ContentType = WindowsRuntime]
  $asTask = ([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object { $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation${"`"}1' })[0]
  function Await($op, [Type]$type) { $t = $asTask.MakeGenericMethod($type).Invoke($null, @($op)); $null = $t.Wait(-1); $t.Result }
  function AwaitAction($op) { $null = ([System.WindowsRuntimeSystemExtensions]::AsTask($op)).Wait(-1) }
  $recognizer = New-Object Windows.Media.SpeechRecognition.SpeechRecognizer
  $topic = New-Object Windows.Media.SpeechRecognition.SpeechRecognitionTopicConstraint([Windows.Media.SpeechRecognition.SpeechRecognitionScenario]::Dictation, 'dictation')
  $recognizer.Constraints.Add($topic)
  $compiled = Await ($recognizer.CompileConstraintsAsync()) ([Windows.Media.SpeechRecognition.SpeechRecognitionCompilationResult])
  if ($compiled.Status -ne [Windows.Media.SpeechRecognition.SpeechRecognitionResultStatus]::Success) {
    Emit @{ type = 'error'; message = 'Windows speech recognition isn''t available. Turn on Online speech recognition in Settings, Privacy & security, Speech.' }; exit
  }
  $recognizer.ContinuousRecognitionSession.AutoStopSilenceTimeout = [TimeSpan]::FromMinutes(5)
  $session = $recognizer.ContinuousRecognitionSession
  Register-ObjectEvent -InputObject $recognizer -EventName HypothesisGenerated -SourceIdentifier heard | Out-Null
  Register-ObjectEvent -InputObject $session -EventName ResultGenerated -SourceIdentifier kept | Out-Null
  Register-ObjectEvent -InputObject $session -EventName Completed -SourceIdentifier ended | Out-Null
  $listening = $false
  function Start-Listening {
    try { AwaitAction ($session.StartAsync()); $script:listening = $true; Emit @{ type = 'state'; state = 'listening' } }
    catch {
      if ($_.Exception.HResult -eq -2147199735 -or "$($_.Exception)" -match '80045509') {
        Emit @{ type = 'error'; message = 'Turn on Online speech recognition in Settings, Privacy & security, Speech, then try again.' }
      } else { Emit @{ type = 'error'; message = 'Couldn''t start the microphone. Check Settings, Privacy & security, Microphone, then try again.' } }
    }
  }
  $kept = ''
  $current = ''
  function Joined { if ($script:kept -and $script:current) { $script:kept + ' ' + $script:current } elseif ($script:kept) { $script:kept } else { $script:current } }
  Start-Listening
  $line = [Console]::In.ReadLineAsync()
  while ($true) {
    foreach ($e in @(Get-Event)) {
      switch ($e.SourceIdentifier) {
        'heard' { $script:current = $e.SourceArgs[1].Hypothesis.Text; Emit @{ type = 'text'; text = (Joined) }; Emit @{ type = 'level'; value = 0.8 } }
        'kept' {
          $text = $e.SourceArgs[1].Result.Text
          if ($text) {
            if ($text -notmatch '[.!?]$') { $text += '.' }
            $script:kept = if ($script:kept) { $script:kept + ' ' + $text } else { $text }
          }
          $script:current = ''; Emit @{ type = 'text'; text = (Joined) }
        }
        'ended' {
          $status = "$($e.SourceArgs[1].Status)"
          if ($script:listening) {
            if ($status -eq 'Success' -or $status -eq 'TimeoutExceeded' -or $status -eq 'Unknown') { AwaitAction ($session.StartAsync()) }
            else { $script:listening = $false; Emit @{ type = 'error'; message = "Listening stopped ($status). Check your microphone and connection, then tap the microphone to keep going." }; Emit @{ type = 'state'; state = 'paused' } }
          }
        }
      }
      Remove-Event -EventIdentifier $e.EventIdentifier
    }
    if ($line.IsCompleted) {
      $command = $line.Result
      if ($command -eq $null -or $command -eq 'stop') { if ($script:listening) { try { AwaitAction ($session.StopAsync()) } catch {} }; exit }
      if ($command -eq 'pause' -and $script:listening) {
        $script:listening = $false
        try { AwaitAction ($session.StopAsync()) } catch {}
        Emit @{ type = 'state'; state = 'paused' }
      }
      if ($command -eq 'resume' -and -not $script:listening) { Start-Listening }
      $line = [Console]::In.ReadLineAsync()
    }
    Start-Sleep -Milliseconds 40
  }
} catch {
  Emit @{ type = 'error'; message = 'Windows speech recognition couldn''t start on this PC. You can still type your task.' }
}
`;

function macHelper(resourcesPath) {
  const packaged = path.join(resourcesPath, "../Helpers/OrbitSpeech");
  if (fs.existsSync(packaged)) return packaged;
  const local = path.join(__dirname, "../macos/.build/widgets/Build/Products/Release/OrbitSpeech");
  return fs.existsSync(local) ? local : null;
}

class VoiceListener {
  constructor({
    send,
    platform = process.platform,
    resourcesPath = process.resourcesPath,
    script = process.env.ORBIT_VOICE_SCRIPT,
  }) {
    this.send = send;
    this.platform = platform;
    this.resourcesPath = resourcesPath;
    this.script = script;
    this.child = null;
    this.timer = null;
  }

  start() {
    this.stop();
    if (this.script) return this.play(this.script);
    let child;
    if (this.platform === "darwin") {
      const helper = macHelper(this.resourcesPath);
      if (!helper)
        return this.send({
          type: "error",
          message: "Voice capture isn't in this copy of Orbit. Use your Mac's Dictation in the task field.",
        });
      child = spawn(helper, [], { stdio: ["pipe", "pipe", "ignore"] });
    } else if (this.platform === "win32") {
      const encoded = Buffer.from(WINDOWS_SCRIPT, "utf16le").toString("base64");
      child = spawn(
        "powershell.exe",
        ["-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-EncodedCommand", encoded],
        {
          stdio: ["pipe", "pipe", "ignore"],
          windowsHide: true,
        },
      );
    } else {
      return this.send({ type: "error", message: "Voice capture isn't available on this system yet." });
    }
    this.child = child;
    let buffered = "";
    child.stdout.setEncoding("utf8");
    child.stdout.on("data", (chunk) => {
      buffered += chunk;
      let end;
      while ((end = buffered.indexOf("\n")) >= 0) {
        const line = buffered.slice(0, end).trim();
        buffered = buffered.slice(end + 1);
        if (!line) continue;
        try {
          const message = JSON.parse(line);
          if (message && typeof message.type === "string") this.send(message);
        } catch {
          // Not one of ours; ignore it.
        }
      }
    });
    child.on("error", () =>
      this.send({ type: "error", message: "Voice capture couldn't start. You can still type your task." }),
    );
    child.on("exit", () => {
      if (this.child === child) {
        this.child = null;
        this.send({ type: "state", state: "stopped" });
      }
    });
  }

  command(name) {
    if (!["pause", "resume", "stop"].includes(name)) return;
    if (this.script) {
      if (name === "pause" || name === "stop") this.stopScript(name === "pause");
      if (name === "resume") this.send({ type: "state", state: "listening" });
      return;
    }
    if (name === "stop") return this.stop();
    if (this.child?.stdin.writable) this.child.stdin.write(name + "\n");
    else if (name === "resume") this.start();
  }

  stop() {
    this.stopScript(false);
    const child = this.child;
    this.child = null;
    if (!child) return;
    try {
      child.stdin.write("stop\n");
      child.stdin.end();
    } catch {
      // Already gone.
    }
    setTimeout(() => child.exitCode === null && child.kill(), 1500).unref?.();
  }

  // Tests: the words arrive a few at a time, as if heard.
  play(script) {
    const words = script.split(/\s+/).filter(Boolean);
    let shown = 0;
    this.send({ type: "state", state: "listening" });
    this.timer = setInterval(() => {
      shown += 1;
      this.send({ type: "text", text: words.slice(0, shown).join(" ") });
      this.send({ type: "level", value: 0.3 + (shown % 5) / 8 });
      if (shown >= words.length) this.stopScript(false);
    }, 40);
  }
  stopScript(paused) {
    if (this.timer) clearInterval(this.timer);
    this.timer = null;
    if (paused) this.send({ type: "state", state: "paused" });
  }
}

module.exports = { VoiceListener, WINDOWS_SCRIPT };
