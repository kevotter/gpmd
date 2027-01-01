; NSIS installer for kevotter/gpmd, based on Xakura/mdview (MIT).
; Copyright (c) 2026 Xakura
;
; Usage (from repo root):
;   makensis \
;     -DVERSION=0.6.0-alpha.2 \
;     -DVI_VERSION=0.6.0.0 \
;     -DREPO_ROOT="C:\path\to\gpmd" \
;     -DAPP_EXE="C:\path\to\mdview-workspace.exe" \
;     -DOUTPUT_FILE="C:\path\to\mdview-workspace-windows-x86_64-setup.exe" \
;     packaging\windows\mdview.nsi

Unicode True
ManifestDPIAware true
SetCompressor /SOLID lzma

!include "MUI2.nsh"
!include "FileFunc.nsh"
!include "LogicLib.nsh"
!include "x64.nsh"

; Keep installed identities fixed, independent of the input and output filenames.
!define APP_NAME "mdview Workspace"
!define APP_ID "io.github.kevotter.mdview-workspace"
!define APP_BINARY "mdview-workspace.exe"
!define APP_UNINSTALLER "uninstall-mdview-workspace.exe"
!define APP_PUBLISHER "kevotter"
!define APP_URL "https://github.com/kevotter/gpmd"
!define APP_DESCRIPTION "Local Markdown workspace for reading and editing notes, based on Xakura/mdview"

!ifndef VERSION
  !define VERSION "0.6.0-alpha.2"
!endif

; Windows PE version info requires strictly numeric X.X.X.X format.
!ifndef VI_VERSION
  !define VI_VERSION "0.6.0.0"
!endif

; Relative to packaging/windows/ when not overridden with absolute paths.
!ifndef REPO_ROOT
  !define REPO_ROOT "..\.."
!endif

!ifndef APP_EXE
  !define APP_EXE "${REPO_ROOT}\target\x86_64-pc-windows-msvc\release\${APP_BINARY}"
!endif

!ifndef APP_ICON
  !define APP_ICON "${REPO_ROOT}\assets\mdview-workspace.ico"
!endif

!ifndef APP_LICENSE
  !define APP_LICENSE "${REPO_ROOT}\LICENSE"
!endif

!ifndef APP_README
  !define APP_README "${REPO_ROOT}\README.md"
!endif

!ifndef OUTPUT_FILE
  !define OUTPUT_FILE "${REPO_ROOT}\dist\mdview-workspace-windows-x86_64-setup.exe"
!endif

!define INSTALL_DIR "$PROGRAMFILES64\${APP_NAME}"
!define START_MENU_DIR "$SMPROGRAMS\${APP_NAME}"
!define REG_UNINSTALL_KEY "Software\Microsoft\Windows\CurrentVersion\Uninstall\${APP_ID}"
!define PROGID "kevotter.gpmd.Workspace.Markdown"
!define APP_REG_KEY "Software\Classes\Applications\${APP_BINARY}"
!define CAPABILITIES_KEY "Software\${APP_ID}\Capabilities"

; ------------------------------------------------------------------------------
; General installer configuration
; ------------------------------------------------------------------------------
Name "${APP_NAME} ${VERSION}"
OutFile "${OUTPUT_FILE}"
InstallDir "${INSTALL_DIR}"
RequestExecutionLevel admin
ShowInstDetails show
ShowUnInstDetails show
AllowSkipFiles off

BrandingText "${APP_NAME} ${VERSION}"

VIProductVersion "${VI_VERSION}"
VIFileVersion "${VI_VERSION}"
VIAddVersionKey "ProductName" "${APP_NAME}"
VIAddVersionKey "CompanyName" "${APP_PUBLISHER}"
VIAddVersionKey "FileDescription" "${APP_NAME} Setup - ${APP_DESCRIPTION}"
VIAddVersionKey "FileVersion" "${VERSION}"
VIAddVersionKey "ProductVersion" "${VERSION}"
VIAddVersionKey "LegalCopyright" "Copyright (c) 2026 Xakura"

; ------------------------------------------------------------------------------
; Modern UI configuration
; ------------------------------------------------------------------------------
!define MUI_ICON "${APP_ICON}"
!define MUI_UNICON "${APP_ICON}"
!define MUI_ABORTWARNING

!define MUI_WELCOMEPAGE_TITLE "Welcome to ${APP_NAME} ${VERSION} Setup"
!define MUI_WELCOMEPAGE_TEXT "This wizard will install ${APP_NAME} in ${INSTALL_DIR}.$\r$\n$\r$\n${APP_DESCRIPTION}.$\r$\n$\r$\nClick Next to continue."

!define MUI_FINISHPAGE_RUN "$INSTDIR\${APP_BINARY}"
!define MUI_FINISHPAGE_RUN_TEXT "Launch ${APP_NAME}"
!define MUI_FINISHPAGE_RUN_NOTCHECKED

!insertmacro MUI_PAGE_WELCOME
!insertmacro MUI_PAGE_LICENSE "${APP_LICENSE}"
!insertmacro MUI_PAGE_COMPONENTS
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH

!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES

!insertmacro MUI_LANGUAGE "English"

; Check immediately before touching files: reject junctions and invalid attributes.
!macro CheckInstallDirectory
  System::Call 'kernel32::GetFileAttributesW(w "$INSTDIR") i.r0'
  IntOp $0 $0 & 0x410 ; FILE_ATTRIBUTE_DIRECTORY | FILE_ATTRIBUTE_REPARSE_POINT
  ${If} $0 != 16
    MessageBox MB_ICONSTOP|MB_OK "Cannot verify ${INSTALL_DIR} as a regular directory." /SD IDOK
    Abort
  ${EndIf}
!macroend

Function .onInit
  ${IfNot} ${RunningX64}
    MessageBox MB_ICONSTOP|MB_OK "${APP_NAME} requires a 64-bit version of Windows." /SD IDOK
    Abort
  ${EndIf}
  SetRegView 64
  SetShellVarContext all
  ; No directory page, InstallDirRegKey or /D= override into a shared directory.
  ${If} $INSTDIR != "${INSTALL_DIR}"
    MessageBox MB_ICONSTOP|MB_OK "${APP_NAME} requires its own directory: ${INSTALL_DIR}." /SD IDOK
    Abort
  ${EndIf}
FunctionEnd

Function un.onInit
  SetRegView 64
  SetShellVarContext all
  ReadRegStr $0 HKLM "${REG_UNINSTALL_KEY}" "InstallLocation"
  ${If} $INSTDIR != "${INSTALL_DIR}"
  ${OrIf} $0 != $INSTDIR
    MessageBox MB_ICONSTOP|MB_OK "No matching ${APP_NAME} installation found." /SD IDOK
    Abort
  ${EndIf}
FunctionEnd

; Advertise a candidate only. Never write or restore extension defaults or UserChoice.
!macro RegisterOpenWithExt EXT
  WriteRegStr HKLM "${APP_REG_KEY}\SupportedTypes" "${EXT}" ""
  WriteRegStr HKLM "Software\Classes\${EXT}\OpenWithProgids" "${PROGID}" ""
  WriteRegStr HKLM "${CAPABILITIES_KEY}\FileAssociations" "${EXT}" "${PROGID}"
!macroend

!macro RefreshShellAssociations
  ; SHCNE_ASSOCCHANGED = 0x08000000, SHCNF_IDLIST = 0
  System::Call 'shell32::SHChangeNotify(i 0x08000000, i 0, p 0, p 0)'
!macroend

; ------------------------------------------------------------------------------
; Sections
; ------------------------------------------------------------------------------
Section "${APP_NAME} (required)" SecMain
  SectionIn RO

  CreateDirectory "${INSTALL_DIR}"
  !insertmacro CheckInstallDirectory
  ; Only an upgrade may replace an existing payload.
  ReadRegStr $0 HKLM "${REG_UNINSTALL_KEY}" "InstallLocation"
  ${If} $0 != $INSTDIR
    ${If} ${FileExists} "$INSTDIR\${APP_BINARY}"
    ${OrIf} ${FileExists} "$INSTDIR\${APP_UNINSTALLER}"
    ${OrIf} ${FileExists} "$INSTDIR\mdview-workspace.ico"
    ${OrIf} ${FileExists} "$INSTDIR\mdview-workspace-LICENSE.txt"
    ${OrIf} ${FileExists} "$INSTDIR\mdview-workspace-README.md"
      Abort "Files already exist in ${INSTALL_DIR} without a matching installation."
    ${EndIf}
  ${EndIf}
  ClearErrors
  SetOutPath "$INSTDIR"
  ${If} ${Errors}
    Abort "Cannot open ${INSTALL_DIR}."
  ${EndIf}
  File "/oname=${APP_BINARY}" "${APP_EXE}"
  File "/oname=mdview-workspace.ico" "${APP_ICON}"
  File "/oname=mdview-workspace-LICENSE.txt" "${APP_LICENSE}"
  File "/oname=mdview-workspace-README.md" "${APP_README}"
  WriteUninstaller "$INSTDIR\${APP_UNINSTALLER}"
  ${If} ${Errors}
    Abort "Cannot write the ${APP_NAME} uninstaller."
  ${EndIf}

  CreateDirectory "${START_MENU_DIR}"
  CreateShortcut "${START_MENU_DIR}\${APP_NAME}.lnk" "$INSTDIR\${APP_BINARY}" "" "$INSTDIR\mdview-workspace.ico" 0
  CreateShortcut "${START_MENU_DIR}\Uninstall ${APP_NAME}.lnk" "$INSTDIR\${APP_UNINSTALLER}" "" "$INSTDIR\mdview-workspace.ico" 0

  ; Add/Remove Programs registration
  WriteRegStr HKLM "${REG_UNINSTALL_KEY}" "DisplayName" "${APP_NAME}"
  WriteRegStr HKLM "${REG_UNINSTALL_KEY}" "DisplayVersion" "${VERSION}"
  WriteRegStr HKLM "${REG_UNINSTALL_KEY}" "Publisher" "${APP_PUBLISHER}"
  WriteRegStr HKLM "${REG_UNINSTALL_KEY}" "URLInfoAbout" "${APP_URL}"
  WriteRegStr HKLM "${REG_UNINSTALL_KEY}" "HelpLink" "${APP_URL}"
  WriteRegStr HKLM "${REG_UNINSTALL_KEY}" "Comments" "${APP_DESCRIPTION}"
  WriteRegStr HKLM "${REG_UNINSTALL_KEY}" "DisplayIcon" "$INSTDIR\mdview-workspace.ico"
  WriteRegStr HKLM "${REG_UNINSTALL_KEY}" "InstallLocation" "$INSTDIR"
  WriteRegStr HKLM "${REG_UNINSTALL_KEY}" "UninstallString" "$\"$INSTDIR\${APP_UNINSTALLER}$\""
  WriteRegStr HKLM "${REG_UNINSTALL_KEY}" "QuietUninstallString" "$\"$INSTDIR\${APP_UNINSTALLER}$\" /S"
  WriteRegDWORD HKLM "${REG_UNINSTALL_KEY}" "NoModify" 1
  WriteRegDWORD HKLM "${REG_UNINSTALL_KEY}" "NoRepair" 1

  ${GetSize} "$INSTDIR" "/S=0K /G=0" $0 $1 $2
  IntFmt $0 "0x%08X" $0
  WriteRegDWORD HKLM "${REG_UNINSTALL_KEY}" "EstimatedSize" "$0"
SectionEnd

Section /o "Desktop Shortcut" SecDesktop
  ${IfNot} ${FileExists} "$DESKTOP\${APP_NAME}.lnk"
    ClearErrors
    CreateShortcut "$DESKTOP\${APP_NAME}.lnk" "$INSTDIR\${APP_BINARY}" "" "$INSTDIR\mdview-workspace.ico" 0
    ${IfNot} ${Errors}
      WriteRegDWORD HKLM "${REG_UNINSTALL_KEY}" "DesktopShortcut" 1
    ${EndIf}
  ${EndIf}
SectionEnd

Section /o "Add to 'Open with' menu for Markdown files" SecOpenWith
  WriteRegStr HKLM "Software\Classes\${PROGID}" "" "${APP_NAME} Markdown Document"
  WriteRegStr HKLM "Software\Classes\${PROGID}" "AppUserModelID" "${APP_ID}"
  WriteRegStr HKLM "Software\Classes\${PROGID}\DefaultIcon" "" "$INSTDIR\mdview-workspace.ico,0"
  WriteRegStr HKLM "Software\Classes\${PROGID}\shell\open\command" "" "$\"$INSTDIR\${APP_BINARY}$\" $\"%1$\""
  WriteRegStr HKLM "${APP_REG_KEY}" "FriendlyAppName" "${APP_NAME}"
  WriteRegStr HKLM "${APP_REG_KEY}\DefaultIcon" "" "$INSTDIR\mdview-workspace.ico,0"
  WriteRegStr HKLM "${APP_REG_KEY}\shell\open\command" "" "$\"$INSTDIR\${APP_BINARY}$\" $\"%1$\""

  WriteRegStr HKLM "${CAPABILITIES_KEY}" "ApplicationName" "${APP_NAME}"
  WriteRegStr HKLM "${CAPABILITIES_KEY}" "ApplicationDescription" "${APP_DESCRIPTION}"
  WriteRegStr HKLM "${CAPABILITIES_KEY}" "ApplicationIcon" "$INSTDIR\mdview-workspace.ico,0"
  !insertmacro RegisterOpenWithExt ".md"
  !insertmacro RegisterOpenWithExt ".markdown"
  !insertmacro RegisterOpenWithExt ".mdown"
  !insertmacro RegisterOpenWithExt ".mkd"
  WriteRegStr HKLM "Software\RegisteredApplications" "${APP_NAME}" "${CAPABILITIES_KEY}"
  WriteRegDWORD HKLM "${REG_UNINSTALL_KEY}" "OpenWith" 1
  !insertmacro RefreshShellAssociations
SectionEnd

!insertmacro MUI_FUNCTION_DESCRIPTION_BEGIN
  !insertmacro MUI_DESCRIPTION_TEXT ${SecMain} "Install ${APP_NAME}, Start Menu shortcuts, and uninstaller."
  !insertmacro MUI_DESCRIPTION_TEXT ${SecDesktop} "Create a shortcut to ${APP_NAME} on the Desktop."
  !insertmacro MUI_DESCRIPTION_TEXT ${SecOpenWith} "List ${APP_NAME} in 'Open with' and Windows Settings for .md, .markdown, .mdown, and .mkd files without changing your default editor."
!insertmacro MUI_FUNCTION_DESCRIPTION_END

; ------------------------------------------------------------------------------
; Uninstaller
; ------------------------------------------------------------------------------
Section "Uninstall"
  !insertmacro CheckInstallDirectory
  SetOutPath "$TEMP"
  ClearErrors
  Delete "$INSTDIR\${APP_BINARY}"
  ${If} ${Errors}
    Abort "Cannot remove ${APP_BINARY}. Close ${APP_NAME} and try again."
  ${EndIf}

  ReadRegDWORD $0 HKLM "${REG_UNINSTALL_KEY}" "DesktopShortcut"
  ${If} $0 == 1
    Delete "$DESKTOP\${APP_NAME}.lnk"
  ${EndIf}
  Delete "${START_MENU_DIR}\${APP_NAME}.lnk"
  Delete "${START_MENU_DIR}\Uninstall ${APP_NAME}.lnk"
  RMDir "${START_MENU_DIR}"

  ReadRegDWORD $0 HKLM "${REG_UNINSTALL_KEY}" "OpenWith"
  ${If} $0 == 1
    DeleteRegValue HKLM "Software\RegisteredApplications" "${APP_NAME}"
    DeleteRegKey HKLM "${CAPABILITIES_KEY}"
    DeleteRegValue HKLM "Software\Classes\.md\OpenWithProgids" "${PROGID}"
    DeleteRegValue HKLM "Software\Classes\.markdown\OpenWithProgids" "${PROGID}"
    DeleteRegValue HKLM "Software\Classes\.mdown\OpenWithProgids" "${PROGID}"
    DeleteRegValue HKLM "Software\Classes\.mkd\OpenWithProgids" "${PROGID}"
    DeleteRegKey HKLM "${APP_REG_KEY}"
    DeleteRegKey HKLM "Software\Classes\${PROGID}"
    !insertmacro RefreshShellAssociations
  ${EndIf}

  ; No recursive cleanup, wildcards, shared filenames or profile removal.
  Delete "$INSTDIR\mdview-workspace.ico"
  Delete "$INSTDIR\mdview-workspace-LICENSE.txt"
  Delete "$INSTDIR\mdview-workspace-README.md"
  Delete "$INSTDIR\${APP_UNINSTALLER}"
  RMDir "$INSTDIR"
  DeleteRegKey HKLM "${REG_UNINSTALL_KEY}"
SectionEnd
