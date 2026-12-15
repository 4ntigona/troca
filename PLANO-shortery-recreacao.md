# Plano — recriar no meu app o gatilho "dispositivo conectou/desconectou" do Shortery

Base: análise estática de `base/Shortery.app` v10.1 (2134), binário universal (arm64 + x86_64), sem símbolos Swift.

## 1. O que o Shortery faz (evidências)

### 1.1 Arquitetura
- `ShortcutDaemon` (Swift) mantém ~25 observers e um `shortcutRunner`, `scriptRunner`, `pendingTriggers`, `model`.
- Para dispositivos existe o `DeviceConnectionObserver` (`Classes/Observer/DeviceConnectionObserver.swift`), que agrega watchers:
  - `HIDDevicesWatcher` — `IOHIDManager*` (`IOHIDManagerCreate`, `IOHIDManagerSetDeviceMatching`, `IOHIDManagerRegisterDeviceMatchingCallback`, `IOHIDManagerRegisterDeviceRemovalCallback`, `IOHIDManagerScheduleWithRunLoop`, `IOHIDDeviceGetProperty`).
  - `USBWatcher` (2 instâncias) — `IOServiceMatching` / `IOServiceAddMatchingNotification`; strings `IOSerialBSDClient`, `kUSBProductString`, `kUSBSerialNumberString`.
  - `NetworkVolumesWatcher` — `NSMetadataQuery` / `NSWorkspaceDidMount/DidUnmountNotification`.
  - `ICDeviceWatcher` — `ICDeviceBrowser` (ImageCaptureCore: câmeras/scanners).
  - `AudioRouteMonitor` — CoreAudio (fones Bluetooth que não são HID aparecem pela rota de áudio).
- **Não há CoreBluetooth nem IOBluetooth linkados** (`otool -L`). Ou seja: "Bluetooth" aqui é detectado porque o teclado/mouse HID aparece/some do `IOHIDManager` (vale para HID clássico e BLE HID).
- Callback central: `deviceConnectionChanged(deviceName:deviceID:connected:deviceType:)` (string no binário).
- Estado: ivars `pendingConnectionStates`, `connectedDevices`, `ignoreFirstTriggerEvent`, `delayedAction`, `previousAudioRouteDeviceName`, `connectedDevicesChangedHandler`.

### 1.2 Propriedades lidas de cada dispositivo HID
A função em `0x10007f77c` decodifica `IOHIDDeviceGetProperty` com strings construídas por imediatos ARM64:
`Product`, `SerialNumber`, `UniqueID`, `LocationID`, `VendorID`, `ProductID`.
O matching é aberto: `IOHIDManagerSetDeviceMatching(manager, nil)` (todos os HID), com filtragem em software.

### 1.3 Debounce e supressão inicial
- Strings no observer/daemon: `"initializing, ignoring: "`, `"calling all pending triggers: "`, `"swallowsTrigger(childTrigger:input:)"`, `"useDeviceIDAsInput"`, `"ShortcutCooldown"`, `"Device Connected?"`.
- `ignoreFirstTriggerEvent` suprime os eventos de conexão gerados na enumeração inicial (evita disparar tudo ao abrir o app).
- `pendingConnectionStates` + `delayedAction` = agrupamento/debounce por dispositivo antes de decidir conectado/desconectado.
- Gatilho combinado (AND/OR, janela de tempo) e cooldown existem no produto (localização `en.lproj/Localizable.strings`: `ShortcutCombinedHint`, `ShortcutCombinedWindowLabel`, `ShortcutCooldownHint`).

### 1.4 Como o atalho é executado
- `ShortcutRunner.swift` (pacote `ToolKit_macOS`) usa **ScriptingBridge**: `SBApplication` com bundle id `com.apple.shortcuts.events` (`0x1001a9118`: `alloc` de `SBApplication` + `"com.apple.shortcuts.events"`), `SBShortcut`, seletor `runWithInput:` (selref `0x1002b8dc0`, usado em `0x1001bcd0c` e `0x1001bd2e4`).
- Ação alternativa por script: `NSUserAppleScriptTask` / `NSUserUnixTask` (`runAppleScript(url:fileName:input:)`, `runUnixTask(url:fileName:input:)`).
- Entitlements: sandbox; `com.apple.security.device.bluetooth`, `com.apple.security.automation.apple-events`, `com.apple.security.scripting-targets` → `com.apple.shortcuts.events` → `com.apple.shortcuts.run`.
- Entrada do atalho: nome do dispositivo ou o ID (chave `useDeviceIDAsInput`).
- `ShortcutDaemon.run(trigger:input:userInitiated:)` aplica trial/cooldown antes de chamar o runner.

### 1.5 O que não foi confirmado (limitação)
- Hopper/REA ficou inutilizável (Python indisponível); análise feita com `otool`, `nm`, `strings`, `dyld_info` e leitura manual de disassembly. Sem símbolos Swift, o tempo exato do `delayedAction` e a comparação exata de identidade (nome vs ID vs tipo) não foram extraídos byte a byte.

## 2. Plano de recriação (app Swift simples, só para o meu caso)

### 2.1 Alvo e premissas
- App de barra de menu (`LSUIElement = true`), Swift/SwiftUI, **sem sandbox** (mais simples; HID + ScriptingBridge/Apple Events funcionam direto). Se quiser sandbox, replicar os 3 entitlements acima.
- Iniciar no login: `SMAppService.mainApp.register()` (mesmo framework já usado pelo Shortery).
- Não precisa de CoreBluetooth nem de pareamento próprio: o macOS já conecta o K860/Lift; o app só observa o HID.

### 2.2 Componentes
1. **HIDWatcher** (~80 linhas)
   - `IOHIDManagerCreate`, `IOHIDManagerSetDeviceMatching(nil)`, callbacks `matching`/`removal`, `schedule` no run loop principal.
   - Em cada callback ler `VendorID` (Int), `ProductID` (Int), `Product` (String), `SerialNumber`, `UniqueID`, `LocationID`, `Transport`, `PrimaryUsagePage/PrimaryUsage`.
   - Identidade estável `DeviceKey`: `vendorID + productID + (serialNumber ?? uniqueID)`; nunca usar `LocationID` (muda a cada conexão/porta USB). Fallback para `product` se não houver serial (alguns HID BLE não expõem serial — confirmar com Logi).
2. **Debounce / máquina de estados** (~60 linhas)
   - Conjunto `connected: Set<DeviceKey>`; ao iniciar, popular com `IOHIDManagerCopyDevices` **sem disparar** (equivalente ao `ignoreFirstTriggerEvent`).
   - Em add/remove: guardar estado pendente por dispositivo (ou `DispatchWorkItem` cancelável) com janela ~1,0–1,5 s; quando a janela expira sem nova mudança, comparar com `connected` e só então disparar `onConnect`/`onDisconnect`.
   - Ignorar eventos nos primeiros ~5–10 s após `NSWorkspace.didWakeNotification` (reconexão de teclado ao acordar) — reconciliar estado sem disparar; opcionalmente ignorar com tela bloqueada.
   - Cooldown por regra (ex.: 2–3 s) para não repetir o mesmo atalho.
3. **Motor de regras + UI de configuração** (~150 linhas)
   - Lista ao vivo dos HID conectados (nome, vendor:product, serial) para o usuário escolher o dispositivo — igual ao "Selected Device" do Shortery.
   - Por dispositivo: atalho para **conectar**, atalho para **desconectar**, opção "passar ID do dispositivo como entrada" (equivalente ao `useDeviceIDAsInput`), cooldown.
   - Regra combinada opcional: "todos os dispositivos X, Y desconectados" (AND) ou "qualquer um" (OR) com janela de tempo — cobre K860 + Lift.
   - Persistir regras em JSON/UserDefaults.
4. **Runner** (~50 linhas)
   - Chamar atalho: ScriptingBridge `SBApplication(bundleIdentifier: "com.apple.shortcuts.events")` → `shortcuts` → `runWithInput:` (é o que o Shortery faz; aceita texto simples como entrada).
   - Alternativa sem ScriptingBridge: `Process("/usr/bin/shortcuts", ["run", nome])` (mas `shortcuts run` só aceita entrada por stdin/arquivo, não string direta; para passar deviceID como texto a API de eventos é mais limpa), ou `NSAppleScript`/`NSAppleUserScriptTask` com `tell application "Shortcuts Events" to run shortcut "..." with input "..."`.
   - Sem sandbox, precisa apenas de permissão de Automação (Apple Events) para "Shortcuts" — o sistema pede na primeira execução; `NSAppleEventsUsageDescription` no Info.plist.
5. **Menu bar + logging**
   - Ícone com status; `os.Logger` registrando add/remove/ignored/fired; tela "Eventos recentes" para depurar.

Estimativa: 1 arquivo Swift de ~350–450 linhas + pequena UI SwiftUI.

### 2.3 Configuração para o meu hardware (duas máquinas, um monitor)
Regra no **Mac mini M4** (monitor no DP) — resolve os dois sentidos sozinho:
- K860 (e/ou Lift) **desconectou** → atalho "Monitor → HDMI" (o teclado foi para o MacBook).
- K860 (e/ou Lift) **reconectou** → atalho "Monitor → DP" (voltou para o mini).

No **MacBook Pro M1 Pro** (HDMI), regra espelhada, se quiser que ele também troque o monitor quando o teclado sair/voltar:
- desconectou → atalho "Monitor → DP"
- reconectou → atalho "Monitor → HDMI"

Atalhos: cada um executa a receita do Lunar que troca a entrada do monitor (o app só chama o atalho por nome).

Cuidados:
- **Dois dispositivos**: K860 e Lift vão gerar dois eventos quase simultâneos. Duas regras independentes chamando o mesmo atalho são inofensivas com cooldown; ou usar regra AND ("os dois desconectados") para um único disparo. Recomendado começar pela regra só do **K860** e usar o Lift apenas se o teclado for desligado antes.
- **Identidade**: descobrir vendor/product/serial reais via `ioreg -r -c IOHIDDevice -l | grep -E "Product|VendorID|ProductID|Serial"` ou `system_profiler SPBluetoothDataType`; Logitech vendor = `0x046D`. Se o serial não aparecer no Bluetooth, usar `vendorID+productID` (K860 e Lift têm productIDs distintos).
- **Tela/DDC**: o atalho Lunar só troca a entrada se a saída de vídeo estiver ativa; com o MacBook em clamshell ou tela apagada, testar. O Mac mini recebe o disconnect do HID mesmo com o display em outra entrada (o app continua rodando).
- **Sleep/wake**: ao acordar, o teclado reconecta e pode gerar "connect" espúrio — a janela de reconciliação pós-wake evita trocar o monitor sem querer.
- **Alternativa pronta**: o próprio Shortery (trial/pago) já faz exatamente isso com "Devices" + Combined trigger + cooldown; e o macOS tem `shortcuts` CLI. O app próprio só se justifica se quiser algo leve e específico.

## 3. Testes
1. Log de cada add/remove com propriedades; conferir que abrir o app não dispara nada.
2. Trocar Easy-Switch mini→MacBook: medir atraso (esperado ~1–2 s após o debounce) e confirmar um único disparo do atalho.
3. Voltar MacBook→mini: idem.
4. Dormir/acordar cada Mac e reconectar teclado: não deve disparar troca.
5. Bloquear/desbloquear tela, reiniciar login item (`SMAppService`).
6. Testar com apenas K860, apenas Lift e regra AND.
