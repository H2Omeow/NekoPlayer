; 安裝程式的繁體中文。沒寫在這裡的（本安裝程式用不到的頁面）用 Inno Setup 內建的英文。
; %1、%n、[name] 這些要原樣保留；& 後面的字母是快速鍵。

[LangOptions]
LanguageName=繁體中文
LanguageID=$0404
DialogFontName=Microsoft JhengHei UI
DialogFontSize=9

[Messages]
SetupAppTitle=NekoPlayer 安裝程式
UninstallAppTitle=解除安裝
UninstallAppFullTitle=解除安裝 %1
InformationTitle=提示
ConfirmTitle=確認
ErrorTitle=發生錯誤

SetupLdrStartupMessage=即將安裝 %1。要繼續嗎？
LdrCannotCreateTemp=無法建立暫存檔案，安裝已中止
LdrCannotExecTemp=無法執行暫存資料夾裡的檔案，安裝已中止

LastErrorMessage=%1。%n%n錯誤 %2：%3
SetupFileMissing=缺少檔案 %1。請重新下載安裝檔。
SetupFileCorrupt=安裝檔已損毀，請重新下載。
SetupFileCorruptOrWrongVer=安裝檔已損毀，或與這個安裝程式的版本不符。請重新下載。
InvalidParameter=命令列參數無效：%n%n%1
SetupAlreadyRunning=安裝程式已經在執行了。
WindowsVersionNotSupported=這台電腦的 Windows 版本不受支援。
WindowsServicePackRequired=需要 %1 Service Pack %2 或更新版本。
NotOnThisPlatform=無法在 %1 上執行。
OnlyOnThisPlatform=只能在 %1 上執行。
OnlyOnTheseArchitectures=這個安裝檔只適用於以下處理器架構的 Windows：%n%n%1%n%n請到發布頁下載適合這台電腦的安裝檔。
WinVersionTooLowError=需要 %1 %2 或更新版本。
WinVersionTooHighError=無法安裝在 %1 %2 或更新版本上。
AdminPrivilegesRequired=安裝時需要以系統管理員身分登入。
PowerUserPrivilegesRequired=安裝時需要以系統管理員或 Power Users 群組成員的身分登入。
SetupAppRunningError=%1 正在執行。%n%n請先關閉它，再按「確定」繼續；按「取消」結束安裝。
UninstallAppRunningError=%1 正在執行。%n%n請先關閉它，再按「確定」繼續；按「取消」結束解除安裝。

ErrorCreatingDir=無法建立資料夾「%1」
ErrorTooManyFilesInDir=無法在資料夾「%1」裡建立檔案，裡面的檔案太多了

ExitSetupTitle=結束安裝
ExitSetupMessage=安裝還沒有完成，現在結束的話軟體不會裝上。%n%n以後可以再執行安裝程式來完成安裝。%n%n要結束嗎？
AboutSetupMenuItem=關於安裝程式(&A)...
AboutSetupTitle=關於安裝程式
AboutSetupMessage=%1 版本 %2%n%3%n%n%1 首頁：%n%4

ButtonBack=上一步(&B)
ButtonNext=下一步(&N)
ButtonInstall=安裝(&I)
ButtonOK=確定
ButtonCancel=取消
ButtonYes=是(&Y)
ButtonYesToAll=全部選是(&A)
ButtonNo=否(&N)
ButtonNoToAll=全部選否(&O)
ButtonFinish=完成(&F)
ButtonBrowse=瀏覽(&B)...
ButtonWizardBrowse=瀏覽(&R)...
ButtonNewFolder=新增資料夾(&M)

SelectLanguageTitle=選擇語言
SelectLanguageLabel=選擇您的語言

ClickNext=按「下一步」繼續，按「取消」結束安裝。
BrowseDialogTitle=選擇資料夾
BrowseDialogLabel=在下面選一個資料夾，然後按「確定」。
NewFolderName=新增資料夾

WelcomeLabel1=歡迎安裝 [name]
WelcomeLabel2=即將在這台電腦上安裝 [name/ver]。%n%n建議先關閉其他軟體再繼續。

WizardSelectDir=選擇安裝位置
SelectDirDesc=要把 [name] 裝到哪裡？
SelectDirLabel3=[name] 會裝到下面這個資料夾。
SelectDirBrowseLabel=按「下一步」繼續。想換一個資料夾，按「瀏覽」。
DiskSpaceGBLabel=至少需要 [gb] GB 的可用空間。
DiskSpaceMBLabel=至少需要 [mb] MB 的可用空間。
CannotInstallToNetworkDrive=無法安裝到網路磁碟機。
CannotInstallToUNCPath=無法安裝到 UNC 路徑。
InvalidPath=請輸入包含磁碟機代號的完整路徑，例如：%n%nC:\APP%n%n或者 UNC 路徑：%n%n\\server\share
InvalidDrive=選擇的磁碟機或 UNC 共用不存在，或者無法存取。請換一個。
DiskSpaceWarningTitle=可用空間不足
DiskSpaceWarning=安裝至少需要 %1 KB 的可用空間，但選擇的磁碟機只剩 %2 KB。%n%n仍要繼續嗎？
DirNameTooLong=資料夾名稱或路徑太長。
InvalidDirName=資料夾名稱無效。
BadDirName32=資料夾名稱不能包含下列字元：%n%n%1
DirExistsTitle=資料夾已存在
DirExists=資料夾%n%n%1%n%n已經存在。仍要安裝到這裡嗎？
DirDoesntExistTitle=資料夾不存在
DirDoesntExist=資料夾%n%n%1%n%n不存在。要建立它嗎？

WizardSelectTasks=附加選項
SelectTasksDesc=還需要做些什麼？
SelectTasksLabel2=選擇安裝 [name] 時要一併完成的事情，然後按「下一步」。

WizardSelectProgramGroup=開始功能表資料夾
SelectStartMenuFolderDesc=捷徑放在開始功能表的哪裡？
SelectStartMenuFolderLabel3=捷徑會放到開始功能表裡的這個資料夾。
SelectStartMenuFolderBrowseLabel=按「下一步」繼續。想換一個資料夾，按「瀏覽」。
MustEnterGroupName=請輸入資料夾名稱。
GroupNameTooLong=資料夾名稱或路徑太長。
InvalidGroupName=資料夾名稱無效。
BadGroupName=資料夾名稱不能包含下列字元：%n%n%1
NoProgramGroupCheck2=不建立開始功能表資料夾(&D)

WizardReady=準備安裝
ReadyLabel1=可以開始在這台電腦上安裝 [name] 了。
ReadyLabel2a=按「安裝」開始；想檢查或修改前面的選擇，按「上一步」。
ReadyLabel2b=按「安裝」開始。
ReadyMemoDir=安裝位置：
ReadyMemoType=安裝類型：
ReadyMemoComponents=選擇的元件：
ReadyMemoGroup=開始功能表資料夾：
ReadyMemoTasks=附加選項：

WizardPreparing=正在準備安裝
PreparingDesc=正在準備在這台電腦上安裝 [name]。
PreviousInstallNotCompleted=上一個程式的安裝或解除安裝還沒有完成，需要重新啟動電腦。%n%n重新啟動後，請再次執行安裝程式來安裝 [name]。
CannotContinue=無法繼續安裝，請按「取消」結束。
ApplicationsFound=下列軟體正在使用需要更新的檔案。建議讓安裝程式自動關閉它們。
ApplicationsFound2=下列軟體正在使用需要更新的檔案。建議讓安裝程式自動關閉它們，裝完後會嘗試重新開啟。
CloseApplications=自動關閉這些軟體(&A)
DontCloseApplications=不關閉(&D)
ErrorCloseApplications=沒能自動關閉所有軟體。繼續之前，建議先手動關閉正在使用這些檔案的軟體。
PrepareToInstallNeedsRestart=需要重新啟動電腦。重新啟動後，請再次執行安裝程式來安裝 [name]。%n%n現在重新啟動嗎？

WizardInstalling=正在安裝
InstallingLabel=正在這台電腦上安裝 [name]，請稍候。

FinishedHeadingLabel=[name] 安裝完成
FinishedLabelNoIcons=[name] 已經裝好了。
FinishedLabel=[name] 已經裝好了，可以從捷徑開啟。
ClickFinish=按「完成」結束安裝程式。
FinishedRestartLabel=要完成 [name] 的安裝，需要重新啟動電腦。現在重新啟動嗎？
FinishedRestartMessage=要完成 [name] 的安裝，需要重新啟動電腦。%n%n現在重新啟動嗎？
YesRadio=是，現在重新啟動(&Y)
NoRadio=否，稍後自己重新啟動(&N)
RunEntryExec=執行 %1
RunEntryShellExec=檢視 %1

SetupAborted=安裝沒有完成。%n%n請解決問題後重新執行安裝程式。
AbortRetryIgnoreSelectAction=選擇動作
AbortRetryIgnoreRetry=重試(&T)
AbortRetryIgnoreIgnore=忽略錯誤並繼續(&I)
AbortRetryIgnoreCancel=取消安裝
RetryCancelSelectAction=選擇動作
RetryCancelRetry=重試(&T)
RetryCancelCancel=取消

StatusClosingApplications=正在關閉軟體...
StatusCreateDirs=正在建立資料夾...
StatusExtractFiles=正在解壓縮檔案...
StatusCreateIcons=正在建立捷徑...
StatusCreateIniEntries=正在寫入設定...
StatusCreateRegistryEntries=正在寫入登錄檔...
StatusRegisterFiles=正在註冊檔案...
StatusSavingUninstall=正在儲存解除安裝資訊...
StatusRunProgram=正在收尾...
StatusRestartingApplications=正在重新開啟軟體...
StatusRollback=正在復原變更...

ErrorInternal2=內部錯誤：%1
ErrorFunctionFailedNoCode=%1 失敗
ErrorFunctionFailed=%1 失敗，代碼 %2
ErrorFunctionFailedWithMessage=%1 失敗，代碼 %2。%n%3
ErrorExecutingProgram=無法執行檔案：%n%1
ErrorRegOpenKey=開啟登錄機碼時發生錯誤：%n%1\%2
ErrorRegCreateKey=建立登錄機碼時發生錯誤：%n%1\%2
ErrorRegWriteKey=寫入登錄機碼時發生錯誤：%n%1\%2
ErrorIniEntry=在檔案「%1」裡寫入設定時發生錯誤。

FileAbortRetryIgnoreSkipNotRecommended=略過這個檔案（不建議）(&S)
FileAbortRetryIgnoreIgnoreNotRecommended=忽略錯誤並繼續（不建議）(&I)
SourceIsCorrupted=來源檔案已損毀
SourceDoesntExist=來源檔案「%1」不存在
ExistingFileReadOnly2=現有的檔案是唯讀的，無法取代。
ExistingFileReadOnlyRetry=移除唯讀屬性再試(&R)
ExistingFileReadOnlyKeepExisting=保留現有的檔案(&K)
ErrorReadingExistingDest=讀取現有檔案時發生錯誤：
FileExistsSelectAction=選擇動作
FileExists2=檔案已經存在。
FileExistsOverwriteExisting=覆寫現有的檔案(&O)
FileExistsKeepExisting=保留現有的檔案(&K)
FileExistsOverwriteOrKeepAll=後面的衝突也這樣處理(&D)
ExistingFileNewerSelectAction=選擇動作
ExistingFileNewer2=現有的檔案比要安裝的更新。
ExistingFileNewerOverwriteExisting=覆寫現有的檔案(&O)
ExistingFileNewerKeepExisting=保留現有的檔案（建議）(&K)
ExistingFileNewerOverwriteOrKeepAll=後面的衝突也這樣處理(&D)
ErrorChangingAttr=修改現有檔案的屬性時發生錯誤：
ErrorCreatingTemp=在安裝位置建立檔案時發生錯誤：
ErrorReadingSource=讀取來源檔案時發生錯誤：
ErrorCopying=複製檔案時發生錯誤：
ErrorReplacingExistingFile=取代現有檔案時發生錯誤：
ErrorRestartReplace=重新啟動後取代失敗：
ErrorRenamingTemp=在安裝位置重新命名檔案時發生錯誤：

UninstallDisplayNameMark32Bit=32 位元
UninstallDisplayNameMark64Bit=64 位元
UninstallDisplayNameMarkAllUsers=所有使用者
UninstallDisplayNameMarkCurrentUser=目前使用者
ErrorRestartingComputer=沒能重新啟動電腦，請手動重新啟動。

UninstallNotFound=檔案「%1」不存在，無法解除安裝。
UninstallOpenError=無法開啟檔案「%1」，無法解除安裝
UninstallUnsupportedVer=這個版本的解除安裝程式認不出解除安裝記錄「%1」的格式，無法解除安裝
UninstallUnknownEntry=解除安裝記錄裡有認不出的內容（%1）
ConfirmUninstall=確定要解除安裝 %1 和它的所有元件嗎？
UninstallOnlyOnWin64=只能在 64 位元 Windows 上解除安裝。
OnlyAdminCanUninstall=只有系統管理員才能解除安裝。
UninstallStatusLabel=正在從這台電腦上解除安裝 %1，請稍候。
UninstalledAll=%1 已經解除安裝了。
UninstalledMost=%1 已經解除安裝了。%n%n有些內容沒能刪掉，可以自己手動刪除。
UninstalledAndNeedsRestart=要完成 %1 的解除安裝，需要重新啟動電腦。%n%n現在重新啟動嗎？
UninstallDataCorrupted=檔案「%1」已損毀，無法解除安裝
WizardUninstalling=解除安裝進度
StatusUninstalling=正在解除安裝 %1...

ShutdownBlockReasonInstallingApp=正在安裝 %1。
ShutdownBlockReasonUninstallingApp=正在解除安裝 %1。

[CustomMessages]
NameAndVersion=%1 %2
AdditionalIcons=附加捷徑：
CreateDesktopIcon=建立桌面捷徑(&D)
ProgramOnTheWeb=%1 網站
UninstallProgram=解除安裝 %1
LaunchProgram=開啟 %1
