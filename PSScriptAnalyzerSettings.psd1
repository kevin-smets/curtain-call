@{
    # Informational rules such as PSAvoidUsingPositionalParameters only flag style in internal calls.
    Severity     = @('Error', 'Warning')

    ExcludeRules = @(
        # The script talks to the person running -Install, -Toggle or -Uninstall on the console.
        # In Windows PowerShell 5.1 Write-Host goes to the information stream, so it can still be captured.
        'PSAvoidUsingWriteHost'

        # Set-Theme, Remove-Shortcut and Update-TaskTrigger are internal helpers; the script offers no -WhatIf.
        'PSUseShouldProcessForStateChangingFunctions'
    )
}
