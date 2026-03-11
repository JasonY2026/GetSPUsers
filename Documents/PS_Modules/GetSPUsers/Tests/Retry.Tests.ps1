Import-Module "$PSScriptRoot/../GetSPUsers.psm1" -Force

Describe "Invoke-WithRetry" {

    BeforeEach {
        # Reset counter for each test
        Set-Variable -Name "CallCount" -Value 0 -Scope Global
    }

    It "Retries on 429 errors and eventually succeeds" {

        # Mock a command that fails twice, then succeeds
        Mock -CommandName Invoke-Command -MockWith {
            $global:CallCount++

            if ($global:CallCount -lt 3) {
                throw "429 Too Many Requests"
            }

            return "Success"
        }

        $result = Invoke-WithRetry { Invoke-Command }

        $result | Should -Be "Success"
        $global:CallCount | Should -Be 3
    }

    It "Stops retrying after max retries and throws" {

        Mock -CommandName Invoke-Command -MockWith {
            $global:CallCount++
            throw "429 Too Many Requests"
        }

        {
            Invoke-WithRetry { Invoke-Command }
        } | Should -Throw

        $global:CallCount | Should -Be 10
    }

    It "Does not retry for non-429 errors" {

        Mock -CommandName Invoke-Command -MockWith {
            $global:CallCount++
            throw "500 Internal Server Error"
        }

        {
            Invoke-WithRetry { Invoke-Command }
        } | Should -Throw

        $global:CallCount | Should -Be 1
    }

    It "Returns immediately when no error occurs" {

        Mock -CommandName Invoke-Command -MockWith {
            $global:CallCount++
            return "OK"
        }

        $result = Invoke-WithRetry { Invoke-Command }

        $result | Should -Be "OK"
        $global:CallCount | Should -Be 1
    }
}