{ The first page: choose a language. Setup itself can only ask in a small OK/Cancel dialog in one language,
  so this one follows the choice while it is being made. The list starts with the language of Windows. }

type
  TInstallerLanguage = record
    Code: String;
    Name: String;
    Title: String;
    Question: String;
    Proceed: String;
  end;

var
  InstallerLanguages: array of TInstallerLanguage;
  LanguageForm: TSetupForm;
  LanguageQuestion: TNewStaticText;
  LanguageList: TNewComboBox;
  LanguageProceed: TNewButton;

procedure AddLanguage(const Code, Name, Title, Question, Proceed: String);
var
  Count: Integer;
begin
  Count := GetArrayLength(InstallerLanguages);
  SetArrayLength(InstallerLanguages, Count + 1);
  InstallerLanguages[Count].Code := Code;
  InstallerLanguages[Count].Name := Name;
  InstallerLanguages[Count].Title := Title;
  InstallerLanguages[Count].Question := Question;
  InstallerLanguages[Count].Proceed := Proceed;
end;

@ADD_LANGUAGES@

function SelectedLanguage: Integer;
var
  Index: Integer;
begin
  Result := 0;
  for Index := 0 to GetArrayLength(InstallerLanguages) - 1 do
    if InstallerLanguages[Index].Name = LanguageList.Text then
      Result := Index;
end;

procedure ShowLanguageTexts(Sender: TObject);
var
  Index: Integer;
begin
  Index := SelectedLanguage;
  LanguageForm.Caption := InstallerLanguages[Index].Title;
  LanguageQuestion.Caption := InstallerLanguages[Index].Question;
  LanguageProceed.Caption := InstallerLanguages[Index].Proceed;
end;

procedure FillLanguageList;
var
  Index: Integer;
begin
  for Index := 0 to GetArrayLength(InstallerLanguages) - 1 do
    if InstallerLanguages[Index].Code = ActiveLanguage then
      LanguageList.Items.Add(InstallerLanguages[Index].Name);
  for Index := 0 to GetArrayLength(InstallerLanguages) - 1 do
    if InstallerLanguages[Index].Code <> ActiveLanguage then
      LanguageList.Items.Add(InstallerLanguages[Index].Name);
  LanguageList.ItemIndex := 0;
end;

{ The pages after this one get their language when Setup starts, so another language means starting again. }
function RestartInLanguage(const Code: String): Boolean;
var
  Index, ResultCode: Integer;
  Parameters: String;
begin
  Parameters := '/LANG=' + Code;
  for Index := 1 to ParamCount do
    Parameters := Parameters + ' ' + AddQuotes(ParamStr(Index));
  Result := Exec(ExpandConstant('{srcexe}'), Parameters, '', SW_SHOWNORMAL, ewNoWait, ResultCode);
end;

function ChooseLanguage: Boolean;
var
  Code: String;
begin
  AddLanguages;
  LanguageForm := CreateCustomForm;
  try
    LanguageForm.ClientWidth := ScaleX(400);
    LanguageForm.ClientHeight := ScaleY(150);

    LanguageList := TNewComboBox.Create(LanguageForm);
    LanguageList.Parent := LanguageForm;
    LanguageList.Style := csDropDownList;
    LanguageList.Width := ScaleX(170);
    LanguageList.Left := LanguageForm.ClientWidth - LanguageList.Width - ScaleX(20);
    LanguageList.Top := ScaleY(28);

    LanguageQuestion := TNewStaticText.Create(LanguageForm);
    LanguageQuestion.Parent := LanguageForm;
    LanguageQuestion.Left := ScaleX(20);
    LanguageQuestion.Top := LanguageList.Top + ScaleY(4);

    LanguageProceed := TNewButton.Create(LanguageForm);
    LanguageProceed.Parent := LanguageForm;
    LanguageProceed.Width := ScaleX(90);
    LanguageProceed.Height := ScaleY(25);
    LanguageProceed.Left := LanguageForm.ClientWidth - LanguageProceed.Width - ScaleX(20);
    LanguageProceed.Top := LanguageForm.ClientHeight - LanguageProceed.Height - ScaleY(16);
    LanguageProceed.ModalResult := mrOk;
    LanguageProceed.Default := True;

    FillLanguageList;
    ShowLanguageTexts(nil);
    LanguageList.OnChange := @ShowLanguageTexts;
    LanguageForm.ActiveControl := LanguageProceed;

    Result := LanguageForm.ShowModal = mrOk;
    Code := InstallerLanguages[SelectedLanguage].Code;
  finally
    LanguageForm.Free;
  end;
  { Setup goes on in this language when it cannot be started again. }
  if Result and (Code <> ActiveLanguage) then
    Result := not RestartInLanguage(Code);
end;

{ In-app updates run silently, and the restarted Setup already has its language. }
function LanguagePageShown: Boolean;
begin
  Result := not WizardSilent and (ExpandConstant('{param:LANG|}') = '');
end;

function InitializeSetup: Boolean;
begin
  Result := True;
  if LanguagePageShown then
    Result := ChooseLanguage;
end;

{ NekoPlayer starts in the language chosen here, see lib/i18n/app_language.dart. }
function LanguageWasChosen: Boolean;
begin
  Result := not WizardSilent;
end;

function RelaunchAfterUpdate: Boolean;
begin
  Result := WizardSilent and (ExpandConstant('{param:relaunch|0}') = '1');
end;
