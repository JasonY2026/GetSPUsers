Import-Module "$PSScriptRoot/../GetSPUsers.psm1" -Force

Describe "Invoke-Parallel" {

    It "Processes all items" {
        $items = 1..10

        $result = Invoke-Parallel -InputObjects $items -ThrottleLimit 4 -ScriptBlock {
            param($i)
            return ($i * 2)
        }

        $result.Count | Should -Be 10
        $result | Should -Contain 20
    }

    It "Preserves output count even with mixed workloads" {
        $items = 1..25

        $result = Invoke-Parallel -InputObjects $items -ThrottleLimit 5 -ScriptBlock {
            param($i)
            Start-Sleep -Milliseconds (Get-Random -Minimum 1 -Maximum 10)
            return $i
        }

        $result.Count | Should -Be 25
    }

    It "Runs faster than sequential for large sets" -Skip {
        # Optional performance test (skipped by default)
        $items = 1..2000

        $parallel = Measure-Command {
            Invoke-Parallel -InputObjects $items -ThrottleLimit 8 -ScriptBlock {
                param($i)
                Start-Sleep -Milliseconds 1
                return $i
            }
        }

        $sequential = Measure-Command {
            foreach ($i in $items) {
                Start-Sleep -Milliseconds 1
            }
        }

        $parallel.TotalMilliseconds | Should -BeLessThan $sequential.TotalMilliseconds
    }
}

Describe "Get-OptimalThreadCount" {

    It "Returns at least 1 thread" {
        $result = Get-OptimalThreadCount -ItemCount 1
        $result | Should -BeGreaterThan 0
    }

    It "Does not exceed item count" {
        $result = Get-OptimalThreadCount -ItemCount 3
        $result | Should -BeLessOrEqual 3
    }

    It "Caps at 16 threads" {
        $result = Get-OptimalThreadCount -ItemCount 1000
        $result | Should -BeLessOrEqual 16
    }
}