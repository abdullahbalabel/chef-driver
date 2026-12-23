using System.Windows;
using System.Windows.Controls;
using Xunit;

namespace ChefDriver.Tests;

/// When a field that tells nothing about itself is worth a password question.
public class PasswordQuestionTests
{
    [Theory]
    [InlineData("win.notepad", "Untitled - Notepad", false)]
    [InlineData("win.calculatorapp", "Calculator", false)]
    [InlineData("win.excel", "Design.xlsx - Excel", false)]
    [InlineData("win.msedge", "Blog in Arabic", false)]
    [InlineData("win.msedge", "Sign in to your account", true)]
    [InlineData("win.game", "Login", true)]
    [InlineData("win.app", "تسجيل الدخول", true)]
    [InlineData("win.app", "أدخل كلمة المرور", true)]
    [InlineData("win.app", "الرقم السري", true)]
    [InlineData("win.app", "Unlock Vault", true)]
    [InlineData("win.anydesk", "123 456 789", true)]
    [InlineData("win.credentialuibroker", "", true)]
    [InlineData("win.mstsc", "server - Remote Desktop", true)]
    public void OnlyASignInWindowSpeaksForAPassword(string bundle, string title, bool asks) => Assert.Equal(asks, ScreenReader.SignsIn(bundle, title));

    [Theory]
    [InlineData(true)]
    [InlineData(false)]
    public async Task AWindowThatShowsAPasswordFieldDoesToo(bool secret)
    {
        using var stage = new Stage(() => new Window { Title = "Plain", Width = 300, Height = 160, Left = 60, Top = 60, Content = secret ? new PasswordBox() : new TextBox() });
        Assert.Equal(secret, await new ScreenReader().AsksForPassword(stage.Handle));
    }
}
