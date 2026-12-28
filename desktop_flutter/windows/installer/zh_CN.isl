; 安装程序的简体中文。没写在这里的（本安装程序用不到的页面）用 Inno Setup 自带的英文。
; %1、%n、[name] 这些要原样保留；& 后面的字母是快捷键。

[LangOptions]
LanguageName=简体中文
LanguageID=$0804
DialogFontName=Microsoft YaHei UI
DialogFontSize=9

[Messages]
SetupAppTitle=NekoPlayer 安装程序
UninstallAppTitle=卸载
UninstallAppFullTitle=卸载 %1
InformationTitle=提示
ConfirmTitle=确认
ErrorTitle=出错了

SetupLdrStartupMessage=即将安装 %1。要继续吗？
LdrCannotCreateTemp=无法创建临时文件，安装已中止
LdrCannotExecTemp=无法运行临时文件夹里的文件，安装已中止

LastErrorMessage=%1。%n%n错误 %2：%3
SetupFileMissing=缺少文件 %1。请重新下载安装包。
SetupFileCorrupt=安装包已损坏，请重新下载。
SetupFileCorruptOrWrongVer=安装包已损坏，或与这个安装程序的版本不符。请重新下载。
InvalidParameter=命令行参数无效：%n%n%1
SetupAlreadyRunning=安装程序已经在运行了。
WindowsVersionNotSupported=这台电脑的 Windows 版本不受支持。
WindowsServicePackRequired=需要 %1 Service Pack %2 或更高版本。
NotOnThisPlatform=不能在 %1 上运行。
OnlyOnThisPlatform=只能在 %1 上运行。
OnlyOnTheseArchitectures=这个安装包只适用于以下处理器架构的 Windows：%n%n%1%n%n请到发布页下载适合这台电脑的安装包。
WinVersionTooLowError=需要 %1 %2 或更高版本。
WinVersionTooHighError=不能安装在 %1 %2 或更高版本上。
AdminPrivilegesRequired=安装时需要以管理员身份登录。
PowerUserPrivilegesRequired=安装时需要以管理员或 Power Users 组成员的身份登录。
SetupAppRunningError=%1 正在运行。%n%n请先关闭它，再点「确定」继续；点「取消」退出安装。
UninstallAppRunningError=%1 正在运行。%n%n请先关闭它，再点「确定」继续；点「取消」退出卸载。

ErrorCreatingDir=无法创建文件夹「%1」
ErrorTooManyFilesInDir=无法在文件夹「%1」里创建文件，里面的文件太多了

ExitSetupTitle=退出安装
ExitSetupMessage=安装还没有完成，现在退出的话软件不会装上。%n%n以后可以再运行安装程序来完成安装。%n%n要退出吗？
AboutSetupMenuItem=关于安装程序(&A)...
AboutSetupTitle=关于安装程序
AboutSetupMessage=%1 版本 %2%n%3%n%n%1 主页：%n%4

ButtonBack=上一步(&B)
ButtonNext=下一步(&N)
ButtonInstall=安装(&I)
ButtonOK=确定
ButtonCancel=取消
ButtonYes=是(&Y)
ButtonYesToAll=全部选是(&A)
ButtonNo=否(&N)
ButtonNoToAll=全部选否(&O)
ButtonFinish=完成(&F)
ButtonBrowse=浏览(&B)...
ButtonWizardBrowse=浏览(&R)...
ButtonNewFolder=新建文件夹(&M)

SelectLanguageTitle=选择语言
SelectLanguageLabel=选择您的语言

ClickNext=点「下一步」继续，点「取消」退出安装。
BrowseDialogTitle=选择文件夹
BrowseDialogLabel=在下面选一个文件夹，然后点「确定」。
NewFolderName=新建文件夹

WelcomeLabel1=欢迎安装 [name]
WelcomeLabel2=即将在这台电脑上安装 [name/ver]。%n%n建议先关闭其他软件再继续。

WizardSelectDir=选择安装位置
SelectDirDesc=要把 [name] 装到哪里？
SelectDirLabel3=[name] 会装到下面这个文件夹。
SelectDirBrowseLabel=点「下一步」继续。想换一个文件夹，点「浏览」。
DiskSpaceGBLabel=至少需要 [gb] GB 的可用空间。
DiskSpaceMBLabel=至少需要 [mb] MB 的可用空间。
CannotInstallToNetworkDrive=不能安装到网络驱动器。
CannotInstallToUNCPath=不能安装到 UNC 路径。
InvalidPath=请输入带盘符的完整路径，例如：%n%nC:\APP%n%n或者 UNC 路径：%n%n\\server\share
InvalidDrive=选择的驱动器或 UNC 共享不存在，或者无法访问。请换一个。
DiskSpaceWarningTitle=可用空间不足
DiskSpaceWarning=安装至少需要 %1 KB 的可用空间，但选择的驱动器只剩 %2 KB。%n%n仍要继续吗？
DirNameTooLong=文件夹名称或路径太长。
InvalidDirName=文件夹名称无效。
BadDirName32=文件夹名称不能包含下列字符：%n%n%1
DirExistsTitle=文件夹已存在
DirExists=文件夹%n%n%1%n%n已经存在。仍要安装到这里吗？
DirDoesntExistTitle=文件夹不存在
DirDoesntExist=文件夹%n%n%1%n%n不存在。要创建它吗？

WizardSelectTasks=附加选项
SelectTasksDesc=还需要做些什么？
SelectTasksLabel2=选择安装 [name] 时要一并完成的事情，然后点「下一步」。

WizardSelectProgramGroup=开始菜单文件夹
SelectStartMenuFolderDesc=快捷方式放在开始菜单的哪里？
SelectStartMenuFolderLabel3=快捷方式会放到开始菜单里的这个文件夹。
SelectStartMenuFolderBrowseLabel=点「下一步」继续。想换一个文件夹，点「浏览」。
MustEnterGroupName=请输入文件夹名称。
GroupNameTooLong=文件夹名称或路径太长。
InvalidGroupName=文件夹名称无效。
BadGroupName=文件夹名称不能包含下列字符：%n%n%1
NoProgramGroupCheck2=不创建开始菜单文件夹(&D)

WizardReady=准备安装
ReadyLabel1=可以开始在这台电脑上安装 [name] 了。
ReadyLabel2a=点「安装」开始；想检查或修改前面的选择，点「上一步」。
ReadyLabel2b=点「安装」开始。
ReadyMemoDir=安装位置：
ReadyMemoType=安装类型：
ReadyMemoComponents=选择的组件：
ReadyMemoGroup=开始菜单文件夹：
ReadyMemoTasks=附加选项：

WizardPreparing=正在准备安装
PreparingDesc=正在准备在这台电脑上安装 [name]。
PreviousInstallNotCompleted=上一个程序的安装或卸载还没有完成，需要重新启动电脑。%n%n重启后，请再次运行安装程序来安装 [name]。
CannotContinue=无法继续安装，请点「取消」退出。
ApplicationsFound=下列软件正在使用需要更新的文件。建议让安装程序自动关闭它们。
ApplicationsFound2=下列软件正在使用需要更新的文件。建议让安装程序自动关闭它们，装完后会尝试重新打开。
CloseApplications=自动关闭这些软件(&A)
DontCloseApplications=不关闭(&D)
ErrorCloseApplications=没能自动关闭所有软件。继续之前，建议先手动关闭正在使用这些文件的软件。
PrepareToInstallNeedsRestart=需要重新启动电脑。重启后，请再次运行安装程序来安装 [name]。%n%n现在重启吗？

WizardInstalling=正在安装
InstallingLabel=正在这台电脑上安装 [name]，请稍候。

FinishedHeadingLabel=[name] 安装完成
FinishedLabelNoIcons=[name] 已经装好了。
FinishedLabel=[name] 已经装好了，可以从快捷方式打开。
ClickFinish=点「完成」退出安装程序。
FinishedRestartLabel=要完成 [name] 的安装，需要重新启动电脑。现在重启吗？
FinishedRestartMessage=要完成 [name] 的安装，需要重新启动电脑。%n%n现在重启吗？
YesRadio=是，现在重启(&Y)
NoRadio=否，稍后自己重启(&N)
RunEntryExec=运行 %1
RunEntryShellExec=查看 %1

SetupAborted=安装没有完成。%n%n请解决问题后重新运行安装程序。
AbortRetryIgnoreSelectAction=选择操作
AbortRetryIgnoreRetry=重试(&T)
AbortRetryIgnoreIgnore=忽略错误并继续(&I)
AbortRetryIgnoreCancel=取消安装
RetryCancelSelectAction=选择操作
RetryCancelRetry=重试(&T)
RetryCancelCancel=取消

StatusClosingApplications=正在关闭软件...
StatusCreateDirs=正在创建文件夹...
StatusExtractFiles=正在解压文件...
StatusCreateIcons=正在创建快捷方式...
StatusCreateIniEntries=正在写入设置...
StatusCreateRegistryEntries=正在写入注册表...
StatusRegisterFiles=正在注册文件...
StatusSavingUninstall=正在保存卸载信息...
StatusRunProgram=正在收尾...
StatusRestartingApplications=正在重新打开软件...
StatusRollback=正在撤销更改...

ErrorInternal2=内部错误：%1
ErrorFunctionFailedNoCode=%1 失败
ErrorFunctionFailed=%1 失败，代码 %2
ErrorFunctionFailedWithMessage=%1 失败，代码 %2。%n%3
ErrorExecutingProgram=无法运行文件：%n%1
ErrorRegOpenKey=打开注册表项时出错：%n%1\%2
ErrorRegCreateKey=创建注册表项时出错：%n%1\%2
ErrorRegWriteKey=写入注册表项时出错：%n%1\%2
ErrorIniEntry=在文件「%1」里写入设置时出错。

FileAbortRetryIgnoreSkipNotRecommended=跳过这个文件（不建议）(&S)
FileAbortRetryIgnoreIgnoreNotRecommended=忽略错误并继续（不建议）(&I)
SourceIsCorrupted=源文件已损坏
SourceDoesntExist=源文件「%1」不存在
ExistingFileReadOnly2=现有的文件是只读的，无法替换。
ExistingFileReadOnlyRetry=去掉只读属性再试(&R)
ExistingFileReadOnlyKeepExisting=保留现有的文件(&K)
ErrorReadingExistingDest=读取现有文件时出错：
FileExistsSelectAction=选择操作
FileExists2=文件已经存在。
FileExistsOverwriteExisting=覆盖现有的文件(&O)
FileExistsKeepExisting=保留现有的文件(&K)
FileExistsOverwriteOrKeepAll=后面的冲突也这样处理(&D)
ExistingFileNewerSelectAction=选择操作
ExistingFileNewer2=现有的文件比要安装的更新。
ExistingFileNewerOverwriteExisting=覆盖现有的文件(&O)
ExistingFileNewerKeepExisting=保留现有的文件（建议）(&K)
ExistingFileNewerOverwriteOrKeepAll=后面的冲突也这样处理(&D)
ErrorChangingAttr=修改现有文件的属性时出错：
ErrorCreatingTemp=在安装位置创建文件时出错：
ErrorReadingSource=读取源文件时出错：
ErrorCopying=复制文件时出错：
ErrorReplacingExistingFile=替换现有文件时出错：
ErrorRestartReplace=重启后替换失败：
ErrorRenamingTemp=在安装位置重命名文件时出错：

UninstallDisplayNameMark32Bit=32 位
UninstallDisplayNameMark64Bit=64 位
UninstallDisplayNameMarkAllUsers=所有用户
UninstallDisplayNameMarkCurrentUser=当前用户
ErrorRestartingComputer=没能重新启动电脑，请手动重启。

UninstallNotFound=文件「%1」不存在，无法卸载。
UninstallOpenError=无法打开文件「%1」，无法卸载
UninstallUnsupportedVer=这个版本的卸载程序认不出卸载记录「%1」的格式，无法卸载
UninstallUnknownEntry=卸载记录里有认不出的内容（%1）
ConfirmUninstall=确定要卸载 %1 和它的所有组件吗？
UninstallOnlyOnWin64=只能在 64 位 Windows 上卸载。
OnlyAdminCanUninstall=只有管理员才能卸载。
UninstallStatusLabel=正在从这台电脑上卸载 %1，请稍候。
UninstalledAll=%1 已经卸载了。
UninstalledMost=%1 已经卸载了。%n%n有些内容没能删掉，可以自己手动删除。
UninstalledAndNeedsRestart=要完成 %1 的卸载，需要重新启动电脑。%n%n现在重启吗？
UninstallDataCorrupted=文件「%1」已损坏，无法卸载
WizardUninstalling=卸载进度
StatusUninstalling=正在卸载 %1...

ShutdownBlockReasonInstallingApp=正在安装 %1。
ShutdownBlockReasonUninstallingApp=正在卸载 %1。

[CustomMessages]
NameAndVersion=%1 %2
AdditionalIcons=附加快捷方式：
CreateDesktopIcon=创建桌面快捷方式(&D)
ProgramOnTheWeb=%1 网站
UninstallProgram=卸载 %1
LaunchProgram=打开 %1
