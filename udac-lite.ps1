# ==========================================
# Active Directory Manager PowerShell
# Compatible with Samba AD and Microsoft AD
# Replacement for RSAT tools
# ==========================================

# Set UTF-8 encoding for console and prevent auto-close
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8
$Host.UI.RawUI.WindowTitle = "Active Directory Manager"

# Function to prevent script from closing
function Prevent-AutoClose {
    try {
        $Host.SetShouldExit($false)
    } catch {
        # Fallback for older PowerShell versions
    }
}

# Import ActiveDirectory module if available
try {
    Import-Module ActiveDirectory -ErrorAction Stop
    $UseADModule = $true
    Write-Host "ActiveDirectory Module loaded successfully!" -ForegroundColor Green
} catch {
    Write-Host "ActiveDirectory Module not found. Using direct LDAP commands." -ForegroundColor Yellow
    $UseADModule = $false
}

# Global variables
$Global:Domain = ""
$Global:DomainController = ""
$Global:Credential = $null
$Global:SelectedObject = $null
$Global:SelectedObjectType = ""

# Function to connect to domain
function Connect-ToDomain {
    param(
        [string]$DomainName,
        [string]$DCServer
    )
    
    try {
        $Global:Domain = $DomainName
        $Global:DomainController = $DCServer
        
        # Request credentials
        $Global:Credential = Get-Credential -Message "Enter domain administrator credentials for $DomainName"
        
        if (!$Global:Credential) {
            Write-Host "Credentials are required to continue!" -ForegroundColor Red
            return $false
        }
        
        # Test connection
        if ($UseADModule) {
            $testOU = Get-ADOrganizationalUnit -Filter "Name -eq 'Users'" -Server $DCServer -Credential $Global:Credential -ErrorAction Stop
            Write-Host "Successfully connected to domain $DomainName!" -ForegroundColor Green
        } else {
            # Test using DirectorySearcher for Samba compatibility
            $searcher = New-Object DirectoryServices.DirectorySearcher
            $searcher.SearchRoot = "LDAP://$DCServer/DC=$($DomainName.Replace('.', ',DC='))"
            $searcher.Filter = "(objectClass=organizationalUnit)"
            $result = $searcher.FindOne()
            if ($result) {
                Write-Host "User or group not found!" -ForegroundColor Red
            }
        }
    } catch {
        Write-Host "Error adding user to group: $($_.Exception.Message)" -ForegroundColor Red
    }
}

# Function to remove user
function Remove-DomainUser {
    param(
        [Parameter(Mandatory=$true)]
        [string]$UserName
    )
    
    $confirm = Read-Host "Are you sure you want to delete user $UserName? (Y/N)"
    if ($confirm -ne "Y" -and $confirm -ne "y") {
        Write-Host "Operation cancelled." -ForegroundColor Yellow
        return
    }
    
    try {
        if ($UseADModule) {
            Remove-ADUser -Identity $UserName -Server $Global:DomainController -Credential $Global:Credential -Confirm:$false
            Write-Host "User $UserName removed successfully!" -ForegroundColor Green
        } else {
            # Implementation for Samba
            $searcher = New-Object DirectoryServices.DirectorySearcher
            $searcher.SearchRoot = "LDAP://$Global:DomainController/DC=$($Global:Domain.Replace('.', ',DC='))"
            $searcher.Filter = "(&(objectClass=user)(sAMAccountName=$UserName))"
            
            $result = $searcher.FindOne()
            if ($result) {
                $parentEntry = $result.GetDirectoryEntry().Parent
                $parentEntry.psbase.username = $Global:Credential.UserName
                $parentEntry.psbase.password = $Global:Credential.GetNetworkCredential().Password
                $parentEntry.Children.Remove($result.GetDirectoryEntry())
                Write-Host "User $UserName removed successfully!" -ForegroundColor Green
            } else {
                Write-Host "User $UserName not found!" -ForegroundColor Red
            }
        }
    } catch {
        Write-Host "Error removing user: $($_.Exception.Message)" -ForegroundColor Red
    }
}

# Function to move user between OUs
function Move-DomainUser {
    param(
        [Parameter(Mandatory=$true)]
        [string]$UserName,
        [Parameter(Mandatory=$true)]
        [string]$TargetOU
    )
    
    try {
        if ($UseADModule) {
            Move-ADObject -Identity (Get-ADUser $UserName -Server $Global:DomainController -Credential $Global:Credential).DistinguishedName -TargetPath $TargetOU -Server $Global:DomainController -Credential $Global:Credential
            Write-Host "User $UserName moved to $TargetOU successfully!" -ForegroundColor Green
        } else {
            Write-Host "Move user function requires ActiveDirectory module." -ForegroundColor Yellow
        }
    } catch {
        Write-Host "Error moving user: $($_.Exception.Message)" -ForegroundColor Red
    }
}

# Function to list computers
function Get-DomainComputers {
    try {
        if ($UseADModule) {
            $Computers = Get-ADComputer -Filter * -Properties LastLogonDate, OperatingSystem -Server $Global:DomainController -Credential $Global:Credential | Sort-Object Name
            
            Write-Host "`nComputers found:" -ForegroundColor Cyan
            Write-Host "================" -ForegroundColor Cyan
            
            foreach ($Computer in $Computers) {
                $lastLogon = if ($Computer.LastLogonDate) { $Computer.LastLogonDate.ToString("dd/MM/yyyy HH:mm") } else { "Never" }
                $os = if ($Computer.OperatingSystem) { $Computer.OperatingSystem } else { "N/A" }
                
                Write-Host "Name: $($Computer.Name)" -ForegroundColor Yellow
                Write-Host "  OS: $os" -ForegroundColor White
                Write-Host "  Last Logon: $lastLogon" -ForegroundColor White
                Write-Host "  DN: $($Computer.DistinguishedName)" -ForegroundColor Gray
                Write-Host ""
            }
        } else {
            # Implementation for Samba
            $searcher = New-Object DirectoryServices.DirectorySearcher
            $searcher.SearchRoot = "LDAP://$Global:DomainController/DC=$($Global:Domain.Replace('.', ',DC='))"
            $searcher.Filter = "(objectClass=computer)"
            $searcher.PageSize = 1000
            
            $results = $searcher.FindAll()
            
            Write-Host "`nComputers found:" -ForegroundColor Cyan
            Write-Host "================" -ForegroundColor Cyan
            
            foreach ($result in $results) {
                $name = $result.Properties["name"][0]
                $dn = $result.Properties["distinguishedname"][0]
                $os = if ($result.Properties["operatingsystem"]) { $result.Properties["operatingsystem"][0] } else { "N/A" }
                
                Write-Host "Name: $name" -ForegroundColor Yellow
                Write-Host "  OS: $os" -ForegroundColor White
                Write-Host "  DN: $dn" -ForegroundColor Gray
                Write-Host ""
            }
        }
    } catch {
        Write-Host "Error listing computers: $($_.Exception.Message)" -ForegroundColor Red
    }
}

# Function to search computers
function Search-DomainComputer {
    param([Parameter(Mandatory=$true)][string]$SearchTerm)
    
    try {
        if ($UseADModule) {
            $computers = Get-ADComputer -Filter "Name -like '*$SearchTerm*' -or SamAccountName -like '*$SearchTerm*'" -Properties LastLogonDate, OperatingSystem, Description -Server $Global:DomainController -Credential $Global:Credential
            
            if ($computers.Count -eq 0) {
                Write-Host "No computers found with term: $SearchTerm" -ForegroundColor Yellow
                return @()
            }
            
            return $computers
        } else {
            # Implementation for Samba
            $searcher = New-Object DirectoryServices.DirectorySearcher
            $searcher.SearchRoot = "LDAP://$Global:DomainController/DC=$($Global:Domain.Replace('.', ',DC='))"
            $searcher.Filter = "(&(objectClass=computer)(|(name=*$SearchTerm*)(sAMAccountName=*$SearchTerm*)))"
            $searcher.PageSize = 1000
            
            $results = $searcher.FindAll()
            $computers = @()
            
            foreach ($result in $results) {
                $computers += [PSCustomObject]@{
                    Name = $result.Properties["name"][0]
                    SamAccountName = $result.Properties["samaccountname"][0]
                    DistinguishedName = $result.Properties["distinguishedname"][0]
                    OperatingSystem = if($result.Properties["operatingsystem"]) { $result.Properties["operatingsystem"][0] } else { "" }
                    Description = if($result.Properties["description"]) { $result.Properties["description"][0] } else { "" }
                    LastLogonDate = "N/A"
                }
            }
            
            return $computers
        }
    } catch {
        Write-Host "Error searching computers: $($_.Exception.Message)" -ForegroundColor Red
        return @()
    }
}

# Function to search domain objects (unified search)
function Search-DomainObjects {
    param([Parameter(Mandatory=$true)][string]$SearchTerm)
    
    $results = @()
    
    Write-Host "Searching users..." -ForegroundColor Yellow
    try {
        if ($UseADModule) {
            $users = Get-ADUser -Filter "Name -like '*$SearchTerm*' -or SamAccountName -like '*$SearchTerm*' -or EmailAddress -like '*$SearchTerm*'" -Properties DisplayName, EmailAddress, LastLogonDate, Enabled, Department -Server $Global:DomainController -Credential $Global:Credential
            
            foreach ($user in $users) {
                $results += [PSCustomObject]@{
                    Type = "User"
                    Name = $user.DisplayName
                    SamAccountName = $user.SamAccountName
                    Email = $user.EmailAddress
                    DistinguishedName = $user.DistinguishedName
                    Status = if ($user.Enabled) { "Active" } else { "Disabled" }
                    LastLogon = if ($user.LastLogonDate) { $user.LastLogonDate.ToString("dd/MM/yyyy HH:mm") } else { "Never" }
                    Department = $user.Department
                    OperatingSystem = ""
                    ObjectClass = "user"
                    ADObject = $user
                }
            }
        } else {
            # Implementation for Samba - Users
            $searcher = New-Object DirectoryServices.DirectorySearcher
            $searcher.SearchRoot = "LDAP://$Global:DomainController/DC=$($Global:Domain.Replace('.', ',DC='))"
            $searcher.Filter = "(&(objectClass=user)(!(objectClass=computer))(|(name=*$SearchTerm*)(sAMAccountName=*$SearchTerm*)(mail=*$SearchTerm*)))"
            $searcher.PageSize = 1000
            
            $userResults = $searcher.FindAll()
            foreach ($result in $userResults) {
                $results += [PSCustomObject]@{
                    Type = "User"
                    Name = $result.Properties["name"][0]
                    SamAccountName = $result.Properties["samaccountname"][0]
                    Email = if($result.Properties["mail"]) { $result.Properties["mail"][0] } else { "" }
                    DistinguishedName = $result.Properties["distinguishedname"][0]
                    Status = "N/A"
                    LastLogon = "N/A"
                    Department = ""
                    OperatingSystem = ""
                    ObjectClass = "user"
                    ADObject = $result
                }
            }
        }
    } catch {
        Write-Host "Error searching users: $($_.Exception.Message)" -ForegroundColor Yellow
    }
    
    Write-Host "Searching computers..." -ForegroundColor Yellow
    try {
        $computers = Search-DomainComputer -SearchTerm $SearchTerm
        
        foreach ($computer in $computers) {
            $results += [PSCustomObject]@{
                Type = "Computer"
                Name = $computer.Name
                SamAccountName = $computer.SamAccountName
                Email = ""
                DistinguishedName = $computer.DistinguishedName
                Status = "N/A"
                LastLogon = if ($computer.LastLogonDate) { $computer.LastLogonDate.ToString("dd/MM/yyyy HH:mm") } else { "N/A" }
                Department = ""
                OperatingSystem = $computer.OperatingSystem
                ObjectClass = "computer"
                ADObject = $computer
            }
        }
    } catch {
        Write-Host "Error searching computers: $($_.Exception.Message)" -ForegroundColor Yellow
    }
    
    return $results
}

# Function to import users from CSV
function Import-UsersFromCSV {
    param([Parameter(Mandatory=$true)][string]$CSVPath)
    
    if (-not (Test-Path $CSVPath)) {
        Write-Host "CSV file not found: $CSVPath" -ForegroundColor Red
        return
    }
    
    try {
        $users = Import-Csv $CSVPath -Encoding UTF8
        $successCount = 0
        $errorCount = 0
        
        Write-Host "Importing users from file: $CSVPath" -ForegroundColor Cyan
        Write-Host "Total users found: $($users.Count)" -ForegroundColor Yellow
        Write-Host ""
        
        foreach ($user in $users) {
            try {
                Write-Host "Creating user: $($user.UserName)..." -NoNewline
                
                New-DomainUser -UserName $user.UserName -Password $user.Password -OrganizationalUnit $user.OU -FirstName $user.FirstName -LastName $user.LastName -Email $user.Email -Description $user.Description
                
                if ($user.Groups) {
                    $groups = $user.Groups -split ";"
                    foreach ($group in $groups) {
                        if ($group.Trim()) {
                            Add-UserToGroup -UserName $user.UserName -GroupName $group.Trim()
                        }
                    }
                }
                
                Write-Host " [OK]" -ForegroundColor Green
                $successCount++
                
            } catch {
                Write-Host " [ERROR: $($_.Exception.Message)]" -ForegroundColor Red
                $errorCount++
            }
        }
        
        Write-Host ""
        Write-Host "Import completed!" -ForegroundColor Cyan
        Write-Host "Success: $successCount" -ForegroundColor Green
        Write-Host "Errors: $errorCount" -ForegroundColor Red
        
    } catch {
        Write-Host "Error processing CSV file: $($_.Exception.Message)" -ForegroundColor Red
    }
}

# Function to export users to CSV
function Export-UsersToCSV {
    param([string]$OutputPath = "users_export.csv")
    
    try {
        if ($UseADModule) {
            $users = Get-ADUser -Filter * -Properties DisplayName, EmailAddress, Department, Title, Manager -Server $Global:DomainController -Credential $Global:Credential
            
            $exportData = $users | Select-Object @{N='UserName';E={$_.SamAccountName}}, 
                                               @{N='DisplayName';E={$_.DisplayName}},
                                               @{N='FirstName';E={$_.GivenName}},
                                               @{N='LastName';E={$_.Surname}},
                                               @{N='Email';E={$_.EmailAddress}},
                                               @{N='Department';E={$_.Department}},
                                               @{N='Title';E={$_.Title}},
                                               @{N='OU';E={($_.DistinguishedName -split ',',2)[1]}},
                                               @{N='Enabled';E={$_.Enabled}},
                                               @{N='LastLogon';E={$_.LastLogonDate}}
        } else {
            # Basic implementation for Samba
            $searcher = New-Object DirectoryServices.DirectorySearcher
            $searcher.SearchRoot = "LDAP://$Global:DomainController/DC=$($Global:Domain.Replace('.', ',DC='))"
            $searcher.Filter = "(&(objectClass=user)(!(objectClass=computer)))"
            $searcher.PageSize = 1000
            
            $results = $searcher.FindAll()
            $exportData = @()
            
            foreach ($result in $results) {
                $exportData += [PSCustomObject]@{
                    UserName = $result.Properties["samaccountname"][0]
                    DisplayName = if($result.Properties["displayname"]) { $result.Properties["displayname"][0] } else { "" }
                    FirstName = if($result.Properties["givenname"]) { $result.Properties["givenname"][0] } else { "" }
                    LastName = if($result.Properties["sn"]) { $result.Properties["sn"][0] } else { "" }
                    Email = if($result.Properties["mail"]) { $result.Properties["mail"][0] } else { "" }
                    OU = ($result.Properties["distinguishedname"][0] -split ',',2)[1]
                    Enabled = "N/A"
                    LastLogon = "N/A"
                }
            }
        }
        
        $exportData | Export-Csv -Path $OutputPath -NoTypeInformation -Encoding UTF8
        Write-Host "Users exported to: $OutputPath" -ForegroundColor Green
        Write-Host "Total users exported: $($exportData.Count)" -ForegroundColor Yellow
        
    } catch {
        Write-Host "Error exporting users: $($_.Exception.Message)" -ForegroundColor Red
    }
}

# Function to create CSV template
function New-UserImportTemplate {
    param([string]$OutputPath = "template_users.csv")
    
    $template = "UserName,Password,FirstName,LastName,Email,OU,Description,Groups`n"
    $template += "john.smith,MyPass@123,John,Smith,john@company.com,`"OU=Users,DC=company,DC=local`",IT Analyst,Domain Users;IT_Team`n"
    $template += "mary.johnson,AnotherPass@456,Mary,Johnson,mary@company.com,`"OU=Users,DC=company,DC=local`",Sales Manager,Domain Users;Sales_Team;Managers"
    
    $template | Out-File -FilePath $OutputPath -Encoding UTF8
    Write-Host "CSV template created at: $OutputPath" -ForegroundColor Green
    Write-Host "Edit the file and use bulk import option." -ForegroundColor Yellow
}

# Function to backup users
function Backup-DomainUsers {
    $timestamp = Get-Date -Format "yyyyMMdd_HHmmss"
    $backupPath = "users_backup_$timestamp.csv"
    
    Export-UsersToCSV -OutputPath $backupPath
    Write-Host "Users backup saved at: $backupPath" -ForegroundColor Green
}

# Function to search workflow
function Start-SearchWorkflow {
    do {
        Clear-Host
        Write-Host "==========================================" -ForegroundColor Cyan
        Write-Host "     SEARCH USERS AND COMPUTERS          " -ForegroundColor Cyan
        Write-Host "==========================================" -ForegroundColor Cyan
        Write-Host ""
        
        if ($Global:SelectedObject) {
            Write-Host "CURRENTLY SELECTED OBJECT:" -ForegroundColor Green
            Write-Host "[$($Global:SelectedObject.Type)] $($Global:SelectedObject.Name) ($($Global:SelectedObject.SamAccountName))" -ForegroundColor Yellow
            Write-Host "OU: $($Global:SelectedObject.DistinguishedName)" -ForegroundColor Gray
            Write-Host ""
            Write-Host "1. Manage Current Object" -ForegroundColor White
            Write-Host "2. Search Another Object" -ForegroundColor White
            Write-Host "0. Back to Main Menu" -ForegroundColor Red
            Write-Host ""
            
            $choice = Read-Host "Choose an option"
            
            switch ($choice) {
                "1" {
                    Show-ObjectOperationsMenu
                    return
                }
                "2" {
                    # Continue to search
                }
                "0" {
                    return
                }
                default {
                    Write-Host "Invalid option!" -ForegroundColor Red
                    Read-Host "Press Enter to continue"
                    continue
                }
            }
        }
        
        Write-Host "Enter search term:" -ForegroundColor Yellow
        Write-Host "(Can be name, login, email for users or name/computer for computers)" -ForegroundColor Gray
        Write-Host ""
        $searchTerm = Read-Host "Search term"
        
        if ([string]::IsNullOrWhiteSpace($searchTerm)) {
            Write-Host "Search term cannot be empty!" -ForegroundColor Red
            Read-Host "Press Enter to continue"
            continue
        }
        
        Write-Host ""
        Write-Host "Searching..." -ForegroundColor Yellow
        
        $results = Search-DomainObjects -SearchTerm $searchTerm
        
        if (Show-SearchResultsAndSelect -Results $results) {
            Show-ObjectOperationsMenu
        }
        
    } while ($true)
}

# Function to show search results and select
function Show-SearchResultsAndSelect {
    param([array]$Results)
    
    if ($Results.Count -eq 0) {
        Write-Host "No objects found!" -ForegroundColor Yellow
        return $false
    }
    
    Clear-Host
    Write-Host "==========================================" -ForegroundColor Cyan
    Write-Host "        SEARCH RESULTS                    " -ForegroundColor Cyan
    Write-Host "==========================================" -ForegroundColor Cyan
    Write-Host ""
    Write-Host "Found $($Results.Count) object(s):" -ForegroundColor Green
    Write-Host ""
    
    for ($i = 0; $i -lt $Results.Count; $i++) {
        $obj = $Results[$i]
        $number = $i + 1
        
        Write-Host "$number. " -NoNewline -ForegroundColor Yellow
        Write-Host "[$($obj.Type)] " -NoNewline -ForegroundColor $(if ($obj.Type -eq "User") { "Green" } else { "Blue" })
        Write-Host "$($obj.Name)" -ForegroundColor White
        Write-Host "    Login: $($obj.SamAccountName)" -ForegroundColor Gray
        
        if ($obj.Type -eq "User") {
            if ($obj.Email) { Write-Host "    Email: $($obj.Email)" -ForegroundColor Gray }
            Write-Host "    Status: $($obj.Status)" -ForegroundColor $(if ($obj.Status -eq "Active") { "Green" } else { "Red" })
            Write-Host "    Last Logon: $($obj.LastLogon)" -ForegroundColor Gray
        } else {
            if ($obj.OperatingSystem) { Write-Host "    OS: $($obj.OperatingSystem)" -ForegroundColor Gray }
            Write-Host "    Last Logon: $($obj.LastLogon)" -ForegroundColor Gray
        }
        
        Write-Host "    OU: $($obj.DistinguishedName)" -ForegroundColor DarkGray
        Write-Host ""
    }
    
    Write-Host "0. Back to menu" -ForegroundColor Red
    Write-Host ""
    
    do {
        $selection = Read-Host "Select an object by number"
        
        if ($selection -eq "0") {
            return $false
        }
        
        $index = [int]$selection - 1
        if ($index -ge 0 -and $index -lt $Results.Count) {
            $Global:SelectedObject = $Results[$index]
            $Global:SelectedObjectType = $Results[$index].Type
            return $true
        } else {
            Write-Host "Invalid selection!" -ForegroundColor Red
        }
    } while ($true)
}

# Function to show object operations menu
function Show-ObjectOperationsMenu {
    do {
        Clear-Host
        Write-Host "==========================================" -ForegroundColor Cyan
        Write-Host "     SELECTED OBJECT OPERATIONS          " -ForegroundColor Cyan
        Write-Host "==========================================" -ForegroundColor Cyan
        Write-Host ""
        
        # Show selected object
        Write-Host "SELECTED OBJECT:" -ForegroundColor Green
        Write-Host "================" -ForegroundColor Green
        Write-Host "Type: $($Global:SelectedObject.Type)" -ForegroundColor Yellow
        Write-Host "Name: $($Global:SelectedObject.Name)" -ForegroundColor White
        Write-Host "Login: $($Global:SelectedObject.SamAccountName)" -ForegroundColor White
        if ($Global:SelectedObject.Email) { Write-Host "Email: $($Global:SelectedObject.Email)" -ForegroundColor White }
        if ($Global:SelectedObject.OperatingSystem) { Write-Host "OS: $($Global:SelectedObject.OperatingSystem)" -ForegroundColor White }
        Write-Host "Status: $($Global:SelectedObject.Status)" -ForegroundColor $(if ($Global:SelectedObject.Status -eq "Active") { "Green" } else { "Red" })
        Write-Host "Current OU: $($Global:SelectedObject.DistinguishedName)" -ForegroundColor Gray
        Write-Host ""
        
        Write-Host "AVAILABLE OPERATIONS:" -ForegroundColor Cyan
        Write-Host "=====================" -ForegroundColor Cyan
        Write-Host ""
        
        if ($Global:SelectedObjectType -eq "User") {
            Write-Host "  USER OPERATIONS:" -ForegroundColor Yellow
            Write-Host "  1. Change Password" -ForegroundColor White
            Write-Host "  2. Unlock/Enable Account" -ForegroundColor White
            Write-Host "  3. Lock/Disable Account" -ForegroundColor White
            Write-Host "  4. Add to Group" -ForegroundColor White
            Write-Host "  5. Remove from Group" -ForegroundColor White
            Write-Host "  6. List User Groups" -ForegroundColor White
        } else {
            Write-Host "  COMPUTER OPERATIONS:" -ForegroundColor Yellow
            Write-Host "  1. Enable Account" -ForegroundColor White
            Write-Host "  2. Disable Account" -ForegroundColor White
            Write-Host "  3. Reset Account" -ForegroundColor White
        }
        
        Write-Host ""
        Write-Host "  COMMON OPERATIONS:" -ForegroundColor Yellow
        Write-Host "  7. Move to Another OU" -ForegroundColor White
        Write-Host "  8. Delete Object" -ForegroundColor White
        Write-Host "  9. Refresh Information" -ForegroundColor White
        Write-Host ""
        Write-Host "  10. Select Another Object" -ForegroundColor White
        Write-Host "  0.  Back to Main Menu" -ForegroundColor Red
        Write-Host ""
        
        $choice = Read-Host "Choose an operation"
        
        switch ($choice) {
            "1" {
                if ($Global:SelectedObjectType -eq "User") {
                    $newPassword = Read-Host "New password" -AsSecureString
                    $newPassword = [Runtime.InteropServices.Marshal]::PtrToStringAuto([Runtime.InteropServices.Marshal]::SecureStringToBSTR($newPassword))
                    Set-UserPassword -UserName $Global:SelectedObject.SamAccountName -NewPassword $newPassword
                }
                Read-Host "Press Enter to continue"
            }
            "7" {
                $targetOU = Select-OrganizationalUnit -Title "Select Target OU for Move Operation"
                if ($targetOU) {
                    Move-DomainUser -UserName $Global:SelectedObject.SamAccountName -TargetOU $targetOU
                    # Update selected object
                    $Global:SelectedObject.DistinguishedName = "CN=$($Global:SelectedObject.SamAccountName),$targetOU"
                }
                Read-Host "Press Enter to continue"
            }
            "10" {
                $Global:SelectedObject = $null
                $Global:SelectedObjectType = ""
                Start-SearchWorkflow
                return
            }
            "0" {
                $Global:SelectedObject = $null
                $Global:SelectedObjectType = ""
                return
            }
            default {
                Write-Host "Operation not implemented yet!" -ForegroundColor Yellow
                Read-Host "Press Enter to continue"
            }
        }
    } while ($true)
}

# Main menu function
function Show-MainMenu {
    do {
        Clear-Host
        Write-Host "==========================================" -ForegroundColor Cyan
        Write-Host "       ACTIVE DIRECTORY MANAGER          " -ForegroundColor Cyan
        Write-Host "==========================================" -ForegroundColor Cyan
        Write-Host ""
        Write-Host "Connected to domain: $Global:Domain" -ForegroundColor Green
        Write-Host "Domain Controller: $Global:DomainController" -ForegroundColor Green
        Write-Host ""
        
        Write-Host "MAIN MENU:" -ForegroundColor Cyan
        Write-Host "==========" -ForegroundColor Cyan
        Write-Host ""
        Write-Host "  STRUCTURE AND NAVIGATION:" -ForegroundColor Yellow
        Write-Host "  1.  List OU Structure" -ForegroundColor White
        Write-Host "  2.  List Users" -ForegroundColor White
        Write-Host "  3.  List Computers" -ForegroundColor White
        Write-Host "  4.  Search and Manage Objects" -ForegroundColor White
        Write-Host ""
        Write-Host "  USER MANAGEMENT:" -ForegroundColor Yellow
        Write-Host "  5.  Create User" -ForegroundColor White
        Write-Host "  6.  Change User Password" -ForegroundColor White
        Write-Host "  7.  Unlock User Account" -ForegroundColor White
        Write-Host "  8.  Add User to Group" -ForegroundColor White
        Write-Host "  9.  Remove User" -ForegroundColor White
        Write-Host "  10. Move User between OUs" -ForegroundColor White
        Write-Host ""
        Write-Host "  BULK OPERATIONS:" -ForegroundColor Yellow
        Write-Host "  11. Import Users (CSV)" -ForegroundColor White
        Write-Host "  12. Export Users (CSV)" -ForegroundColor White
        Write-Host "  13. Create CSV Template" -ForegroundColor White
        Write-Host "  14. Backup Users" -ForegroundColor White
        Write-Host ""
        Write-Host "  SYSTEM:" -ForegroundColor Yellow
        Write-Host "  98. Reconnect to Domain" -ForegroundColor White
        Write-Host "  99. About" -ForegroundColor White
        Write-Host "  0.  Exit" -ForegroundColor Red
        Write-Host ""
        
        if ($Global:SelectedObject) {
            Write-Host "SELECTED OBJECT: [$($Global:SelectedObject.Type)] $($Global:SelectedObject.Name)" -ForegroundColor Yellow
            Write-Host "OU: $($Global:SelectedObject.DistinguishedName)" -ForegroundColor Gray
            Write-Host ""
        }
        
        $choice = Read-Host "Choose an option"
        
        switch ($choice) {
            "1" {
                Show-OUTree
                Read-Host "Press Enter to continue"
            }
            "2" {
                $searchBase = Read-Host "Enter base OU for search (leave empty to search entire domain)"
                Get-DomainUsers -SearchBase $searchBase
                Read-Host "Press Enter to continue"
            }
            "3" {
                Get-DomainComputers
                Read-Host "Press Enter to continue"
            }
            "4" {
                Start-SearchWorkflow
            }
            "5" {
                Write-Host "CREATE NEW USER" -ForegroundColor Green
                Write-Host "===============" -ForegroundColor Green
                
                $userName = Read-Host "Username (login)"
                if ([string]::IsNullOrWhiteSpace($userName)) {
                    Write-Host "Username is required!" -ForegroundColor Red
                    Read-Host "Press Enter to continue"
                    continue
                }
                
                $password = Read-Host "Initial password" -AsSecureString
                $password = [Runtime.InteropServices.Marshal]::PtrToStringAuto([Runtime.InteropServices.Marshal]::SecureStringToBSTR($password))
                if ([string]::IsNullOrWhiteSpace($password)) {
                    Write-Host "Password is required!" -ForegroundColor Red
                    Read-Host "Press Enter to continue"
                    continue
                }
                
                Write-Host ""
                Write-Host "Select target OU for the new user..." -ForegroundColor Yellow
                $ou = Select-OrganizationalUnit -Title "Select Target OU for New User"
                
                if ($ou) {
                    $lastName = Read-Host "Last name (optional)"
                    $email = Read-Host "Email (optional)"
                    $description = Read-Host "Description (optional)"
                    
                    New-DomainUser -UserName $userName -Password $password -OrganizationalUnit $ou -FirstName $firstName -LastName $lastName -Email $email -Description $description
                } else {
                    Write-Host "User creation cancelled - no OU selected." -ForegroundColor Yellow
                }
                
                Read-Host "Press Enter to continue"
            }
            "6" {
                Write-Host "CHANGE USER PASSWORD" -ForegroundColor Green
                Write-Host "====================" -ForegroundColor Green
                
                $selectedUser = Select-User -Title "Select user to change password"
                if ($selectedUser) {
                    $newPassword = Read-Host "New password for $($selectedUser.Name)" -AsSecureString
                    $newPassword = [Runtime.InteropServices.Marshal]::PtrToStringAuto([Runtime.InteropServices.Marshal]::SecureStringToBSTR($newPassword))
                    
                    if (![string]::IsNullOrWhiteSpace($newPassword)) {
                        Set-UserPassword -UserName $selectedUser.SamAccountName -NewPassword $newPassword
                    } else {
                        Write-Host "Password cannot be empty!" -ForegroundColor Red
                    }
                } else {
                    Write-Host "Operation cancelled." -ForegroundColor Yellow
                }
                
                Read-Host "Press Enter to continue"
            }
            "7" {
                Write-Host "UNLOCK USER ACCOUNT" -ForegroundColor Green
                Write-Host "===================" -ForegroundColor Green
                
                $selectedUser = Select-User -Title "Select user to unlock"
                if ($selectedUser) {
                    Unlock-UserAccount -UserName $selectedUser.SamAccountName
                } else {
                    Write-Host "Operation cancelled." -ForegroundColor Yellow
                }
                
                Read-Host "Press Enter to continue"
            }
            "8" {
                Write-Host "ADD USER TO GROUP" -ForegroundColor Green
                Write-Host "=================" -ForegroundColor Green
                
                $selectedUser = Select-User -Title "Select user to add to group"
                if ($selectedUser) {
                    $groupName = Read-Host "Group name"
                    if (![string]::IsNullOrWhiteSpace($groupName)) {
                        Add-UserToGroup -UserName $selectedUser.SamAccountName -GroupName $groupName
                    } else {
                        Write-Host "Group name cannot be empty!" -ForegroundColor Red
                    }
                } else {
                    Write-Host "Operation cancelled." -ForegroundColor Yellow
                }
                
                Read-Host "Press Enter to continue"
            }
            "9" {
                Write-Host "REMOVE USER" -ForegroundColor Red
                Write-Host "===========" -ForegroundColor Red
                
                $selectedUser = Select-User -Title "Select user to remove"
                if ($selectedUser) {
                    Write-Host "Selected user: $($selectedUser.Name) ($($selectedUser.SamAccountName))" -ForegroundColor Yellow
                    Remove-DomainUser -UserName $selectedUser.SamAccountName
                } else {
                    Write-Host "Operation cancelled." -ForegroundColor Yellow
                }
                
                Read-Host "Press Enter to continue"
            }
            "10" {
                Write-Host "MOVE USER BETWEEN OUs" -ForegroundColor Green
                Write-Host "=====================" -ForegroundColor Green
                
                $selectedUser = Select-User -Title "Select user to move"
                if ($selectedUser) {
                    Write-Host "Current user: $($selectedUser.Name)" -ForegroundColor Yellow
                    Write-Host "Current OU: $($selectedUser.DistinguishedName)" -ForegroundColor Gray
                    Write-Host ""
                    Write-Host "Select target OU..." -ForegroundColor Yellow
                    
                    $targetOU = Select-OrganizationalUnit -Title "Select Target OU"
                    if ($targetOU) {
                        Move-DomainUser -UserName $selectedUser.SamAccountName -TargetOU $targetOU
                    } else {
                        Write-Host "Move operation cancelled." -ForegroundColor Yellow
                    }
                } else {
                    Write-Host "Operation cancelled." -ForegroundColor Yellow
                }
                
                Read-Host "Press Enter to continue"
            }
            "11" {
                $csvPath = Read-Host "CSV file path"
                Import-UsersFromCSV -CSVPath $csvPath
                Read-Host "Press Enter to continue"
            }
            "12" {
                $outputPath = Read-Host "Output file name (leave empty for 'users_export.csv')"
                if ([string]::IsNullOrEmpty($outputPath)) { $outputPath = "users_export.csv" }
                Export-UsersToCSV -OutputPath $outputPath
                Read-Host "Press Enter to continue"
            }
            "13" {
                $templatePath = Read-Host "Template name (leave empty for 'template_users.csv')"
                if ([string]::IsNullOrEmpty($templatePath)) { $templatePath = "template_users.csv" }
                New-UserImportTemplate -OutputPath $templatePath
                Read-Host "Press Enter to continue"
            }
            "14" {
                Backup-DomainUsers
                Read-Host "Press Enter to continue"
            }
            "98" {
                Write-Host "Reconnecting to domain..." -ForegroundColor Yellow
                Start-DomainSetup
            }
            "99" {
                Clear-Host
                Write-Host "==========================================" -ForegroundColor Cyan
                Write-Host "       ABOUT AD MANAGER                  " -ForegroundColor Cyan
                Write-Host "==========================================" -ForegroundColor Cyan
                Write-Host ""
                Write-Host "Active Directory Manager PowerShell" -ForegroundColor Green
                Write-Host "Version: 2.0" -ForegroundColor White
                Write-Host ""
                Write-Host "Compatibility:" -ForegroundColor Yellow
                Write-Host "• Microsoft Active Directory (Windows Server)" -ForegroundColor White
                Write-Host "• Samba Active Directory (Linux)" -ForegroundColor White
                Write-Host "• PowerShell 5.1+ on Windows 10/11" -ForegroundColor White
                Write-Host ""
                Write-Host "Features:" -ForegroundColor Yellow
                Write-Host "• Complete user management" -ForegroundColor White
                Write-Host "• Bulk operations via CSV" -ForegroundColor White
                Write-Host "• Compatibility without RSAT modules" -ForegroundColor White
                Write-Host "• User-friendly interface" -ForegroundColor White
                Write-Host ""
                Write-Host "Current status:" -ForegroundColor Yellow
                Write-Host "• Domain: $Global:Domain" -ForegroundColor White
                Write-Host "• DC: $Global:DomainController" -ForegroundColor White
                Write-Host "• AD Module: $(if ($UseADModule) { 'Available' } else { 'Compatibility mode' })" -ForegroundColor White
                if ($Global:SelectedObject) {
                    Write-Host "• Selected Object: [$($Global:SelectedObject.Type)] $($Global:SelectedObject.Name)" -ForegroundColor White
                }
                Write-Host ""
                Read-Host "Press Enter to return to menu"
            }
            "0" {
                Write-Host "Exiting..." -ForegroundColor Green
                break
            }
            default {
                Write-Host "Invalid option!" -ForegroundColor Red
                Read-Host "Press Enter to continue"
            }
        }
    } while ($true)
}

# Start application with mandatory Setup and prevent auto-close
Write-Host "Loading Active Directory Manager..." -ForegroundColor Green
Write-Host "Initializing console settings..." -ForegroundColor Gray

# Prevent auto-close
Prevent-AutoClose

Start-Sleep -Seconds 2

try {
    # Execute initial setup (mandatory connection)
    Start-DomainSetup

    # After connecting, show main menu
    Show-MainMenu
} catch {
    Write-Host "An error occurred: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host ""
} finally {
    # Always prompt before closing
    Write-Host ""
    Write-Host "Active Directory Manager is closing..." -ForegroundColor Yellow
    Read-Host "Press Enter to exit"
}
                    Successfully connected to domain $DomainName!" -ForegroundColor Green
            }
        }
        
        return $true
    } catch {
        Write-Host "Error connecting to domain: $($_.Exception.Message)" -ForegroundColor Red
        return $false
    }
}

# Function to browse and select OU
function Select-OrganizationalUnit {
    param(
        [string]$Title = "Select Organizational Unit",
        [string]$CurrentOU = ""
    )
    
    do {
        Clear-Host
        Write-Host "==========================================" -ForegroundColor Cyan
        Write-Host "        OU BROWSER                        " -ForegroundColor Cyan
        Write-Host "==========================================" -ForegroundColor Cyan
        Write-Host ""
        Write-Host "$Title" -ForegroundColor Green
        Write-Host ""
        
        try {
            # Get domain root DN if no current OU
            if ([string]::IsNullOrEmpty($CurrentOU)) {
                if ($UseADModule) {
                    $CurrentOU = (Get-ADDomain -Server $Global:DomainController -Credential $Global:Credential).DistinguishedName
                } else {
                    $CurrentOU = "DC=$($Global:Domain.Replace('.', ',DC='))"
                }
            }
            
            Write-Host "Current Location: $CurrentOU" -ForegroundColor Yellow
            Write-Host ""
            
            $OUs = @()
            
            if ($UseADModule) {
                # Get child OUs
                $childOUs = Get-ADOrganizationalUnit -Filter * -SearchBase $CurrentOU -SearchScope OneLevel -Server $Global:DomainController -Credential $Global:Credential | Sort-Object Name
                
                foreach ($ou in $childOUs) {
                    $OUs += [PSCustomObject]@{
                        Name = $ou.Name
                        DistinguishedName = $ou.DistinguishedName
                        Type = "OU"
                    }
                }
                
                # Get built-in containers (Users, Computers, etc.)
                try {
                    $containers = Get-ADObject -Filter "ObjectClass -eq 'container'" -SearchBase $CurrentOU -SearchScope OneLevel -Server $Global:DomainController -Credential $Global:Credential | Sort-Object Name
                    foreach ($container in $containers) {
                        $OUs += [PSCustomObject]@{
                            Name = $container.Name
                            DistinguishedName = $container.DistinguishedName
                            Type = "Container"
                        }
                    }
                } catch {
                    # Ignore if containers can't be retrieved
                }
                
            } else {
                # Samba implementation
                $searcher = New-Object DirectoryServices.DirectorySearcher
                $searcher.SearchRoot = "LDAP://$Global:DomainController/$CurrentOU"
                $searcher.Filter = "(|(objectClass=organizationalUnit)(objectClass=container))"
                $searcher.SearchScope = "OneLevel"
                $searcher.PageSize = 1000
                
                $results = $searcher.FindAll()
                foreach ($result in $results) {
                    $OUs += [PSCustomObject]@{
                        Name = $result.Properties["name"][0]
                        DistinguishedName = $result.Properties["distinguishedname"][0]
                        Type = if ($result.Properties["objectclass"] -contains "organizationalUnit") { "OU" } else { "Container" }
                    }
                }
                $OUs = $OUs | Sort-Object Name
            }
            
            # Display navigation options
            Write-Host "NAVIGATION:" -ForegroundColor Cyan
            Write-Host "==========" -ForegroundColor Cyan
            
            if ($CurrentOU -ne "DC=$($Global:Domain.Replace('.', ',DC='))") {
                Write-Host "0. Go Up (Parent OU)" -ForegroundColor White
            }
            Write-Host "S. Select Current OU" -ForegroundColor Green
            Write-Host "X. Cancel" -ForegroundColor Red
            Write-Host ""
            
            if ($OUs.Count -gt 0) {
                Write-Host "CHILD ORGANIZATIONAL UNITS:" -ForegroundColor Cyan
                Write-Host "============================" -ForegroundColor Cyan
                
                for ($i = 0; $i -lt $OUs.Count; $i++) {
                    $number = $i + 1
                    $icon = if ($OUs[$i].Type -eq "OU") { "[OU]" } else { "[CN]" }
                    Write-Host "$number. $icon $($OUs[$i].Name)" -ForegroundColor Yellow
                }
            } else {
                Write-Host "No child OUs found." -ForegroundColor Gray
            }
            
            Write-Host ""
            $choice = Read-Host "Choose an option"
            
            switch ($choice.ToUpper()) {
                "0" {
                    if ($CurrentOU -ne "DC=$($Global:Domain.Replace('.', ',DC='))") {
                        # Go to parent OU
                        $parentDN = ($CurrentOU -split ',',2)[1]
                        if ($parentDN) {
                            $CurrentOU = $parentDN
                        }
                    }
                }
                "S" {
                    return $CurrentOU
                }
                "X" {
                    return $null
                }
                default {
                    $index = [int]$choice - 1
                    if ($index -ge 0 -and $index -lt $OUs.Count) {
                        $CurrentOU = $OUs[$index].DistinguishedName
                    } else {
                        Write-Host "Invalid option!" -ForegroundColor Red
                        Read-Host "Press Enter to continue"
                    }
                }
            }
            
        } catch {
            Write-Host "Error browsing OUs: $($_.Exception.Message)" -ForegroundColor Red
            Read-Host "Press Enter to continue"
            return $null
        }
        
    } while ($true)
}

# Function to select user interactively
function Select-User {
    param([string]$Title = "Select User")
    
    do {
        Clear-Host
        Write-Host "==========================================" -ForegroundColor Cyan
        Write-Host "        USER SELECTOR                     " -ForegroundColor Cyan
        Write-Host "==========================================" -ForegroundColor Cyan
        Write-Host ""
        Write-Host "$Title" -ForegroundColor Green
        Write-Host ""
        
        Write-Host "1. Search by name/login/email" -ForegroundColor White
        Write-Host "2. Browse by OU" -ForegroundColor White
        Write-Host "0. Cancel" -ForegroundColor Red
        Write-Host ""
        
        $choice = Read-Host "Choose search method"
        
        switch ($choice) {
            "1" {
                $searchTerm = Read-Host "Enter search term"
                if (![string]::IsNullOrWhiteSpace($searchTerm)) {
                    $users = Search-DomainObjects -SearchTerm $searchTerm | Where-Object { $_.Type -eq "User" }
                    if ($users.Count -gt 0) {
                        return Select-FromList -Items $users -Title "Select User" -DisplayProperty "Name"
                    } else {
                        Write-Host "No users found!" -ForegroundColor Yellow
                        Read-Host "Press Enter to continue"
                    }
                }
            }
            "2" {
                $selectedOU = Select-OrganizationalUnit -Title "Select OU to browse users"
                if ($selectedOU) {
                    $users = Get-UsersFromOU -SearchBase $selectedOU
                    if ($users.Count -gt 0) {
                        return Select-FromList -Items $users -Title "Select User from OU" -DisplayProperty "Name"
                    } else {
                        Write-Host "No users found in selected OU!" -ForegroundColor Yellow
                        Read-Host "Press Enter to continue"
                    }
                }
            }
            "0" {
                return $null
            }
            default {
                Write-Host "Invalid option!" -ForegroundColor Red
                Read-Host "Press Enter to continue"
            }
        }
    } while ($true)
}

# Function to get users from specific OU
function Get-UsersFromOU {
    param([string]$SearchBase)
    
    $users = @()
    
    try {
        if ($UseADModule) {
            $adUsers = Get-ADUser -Filter * -SearchBase $SearchBase -SearchScope OneLevel -Properties DisplayName, EmailAddress, Enabled -Server $Global:DomainController -Credential $Global:Credential
            
            foreach ($user in $adUsers) {
                $users += [PSCustomObject]@{
                    Name = if ($user.DisplayName) { $user.DisplayName } else { $user.Name }
                    SamAccountName = $user.SamAccountName
                    Email = $user.EmailAddress
                    Enabled = $user.Enabled
                    DistinguishedName = $user.DistinguishedName
                }
            }
        } else {
            $searcher = New-Object DirectoryServices.DirectorySearcher
            $searcher.SearchRoot = "LDAP://$Global:DomainController/$SearchBase"
            $searcher.Filter = "(&(objectClass=user)(!(objectClass=computer)))"
            $searcher.SearchScope = "OneLevel"
            
            $results = $searcher.FindAll()
            foreach ($result in $results) {
                $users += [PSCustomObject]@{
                    Name = $result.Properties["name"][0]
                    SamAccountName = $result.Properties["samaccountname"][0]
                    Email = if ($result.Properties["mail"]) { $result.Properties["mail"][0] } else { "" }
                    Enabled = $true
                    DistinguishedName = $result.Properties["distinguishedname"][0]
                }
            }
        }
    } catch {
        Write-Host "Error retrieving users: $($_.Exception.Message)" -ForegroundColor Red
    }
    
    return $users | Sort-Object Name
}

# Function to select from a list
function Select-FromList {
    param(
        [array]$Items,
        [string]$Title = "Select Item",
        [string]$DisplayProperty = "Name"
    )
    
    if ($Items.Count -eq 0) {
        return $null
    }
    
    do {
        Clear-Host
        Write-Host "==========================================" -ForegroundColor Cyan
        Write-Host "        $Title".PadLeft(20).PadRight(20) -ForegroundColor Cyan
        Write-Host "==========================================" -ForegroundColor Cyan
        Write-Host ""
        
        for ($i = 0; $i -lt $Items.Count; $i++) {
            $number = $i + 1
            $displayText = $Items[$i].$DisplayProperty
            Write-Host "$number. $displayText" -ForegroundColor Yellow
            
            # Show additional info if available
            if ($Items[$i].SamAccountName) {
                Write-Host "    Login: $($Items[$i].SamAccountName)" -ForegroundColor Gray
            }
            if ($Items[$i].Email) {
                Write-Host "    Email: $($Items[$i].Email)" -ForegroundColor Gray
            }
            Write-Host ""
        }
        
        Write-Host "0. Cancel" -ForegroundColor Red
        Write-Host ""
        
        $selection = Read-Host "Select item number"
        
        if ($selection -eq "0") {
            return $null
        }
        
        $index = [int]$selection - 1
        if ($index -ge 0 -and $index -lt $Items.Count) {
            return $Items[$index]
        } else {
            Write-Host "Invalid selection!" -ForegroundColor Red
            Read-Host "Press Enter to continue"
        }
    } while ($true)
}

# Setup/Initial Connection Function
function Start-DomainSetup {
    do {
        Clear-Host
        Write-Host "==========================================" -ForegroundColor Cyan
        Write-Host "       ACTIVE DIRECTORY MANAGER          " -ForegroundColor Cyan
        Write-Host "            INITIAL SETUP                " -ForegroundColor Cyan
        Write-Host "==========================================" -ForegroundColor Cyan
        Write-Host ""
        Write-Host "Welcome to Active Directory Manager!" -ForegroundColor Green
        Write-Host ""
        Write-Host "To get started, you need to connect to a domain." -ForegroundColor Yellow
        Write-Host "This manager is compatible with:" -ForegroundColor White
        Write-Host "  • Microsoft Active Directory" -ForegroundColor White
        Write-Host "  • Samba Active Directory" -ForegroundColor White
        Write-Host ""
        
        # Detect AD module
        if ($UseADModule) {
            Write-Host "✓ ActiveDirectory Module detected" -ForegroundColor Green
        } else {
            Write-Host "! ActiveDirectory Module not found - using compatibility mode" -ForegroundColor Yellow
        }
        Write-Host ""
        
        Write-Host "CONNECTION SETUP:" -ForegroundColor Cyan
        Write-Host "=================" -ForegroundColor Cyan
        
        # Request connection data
        $domain = Read-Host "Enter domain name (ex: company.local, contoso.com)"
        
        if ([string]::IsNullOrWhiteSpace($domain)) {
            Write-Host "Domain name is required!" -ForegroundColor Red
            Read-Host "Press Enter to try again"
            continue
        }
        
        $dc = Read-Host "Enter Domain Controller IP/name (ex: 192.168.1.10, dc01.company.local)"
        
        if ([string]::IsNullOrWhiteSpace($dc)) {
            Write-Host "Domain Controller is required!" -ForegroundColor Red
            Read-Host "Press Enter to try again"
            continue
        }
        
        Write-Host ""
        Write-Host "Attempting to connect to domain..." -ForegroundColor Yellow
        Write-Host "Domain: $domain" -ForegroundColor White
        Write-Host "DC: $dc" -ForegroundColor White
        Write-Host ""
        
        $connected = Connect-ToDomain -DomainName $domain -DCServer $dc
        
        if ($connected) {
            Write-Host ""
            Write-Host "✓ CONNECTION ESTABLISHED SUCCESSFULLY!" -ForegroundColor Green
            Write-Host ""
            Write-Host "Press Enter to access main menu..." -ForegroundColor Yellow
            Read-Host
            break
        } else {
            Write-Host ""
            Write-Host "✗ CONNECTION FAILED!" -ForegroundColor Red
            Write-Host ""
            Write-Host "Possible causes:" -ForegroundColor Yellow
            Write-Host "  • Incorrect credentials" -ForegroundColor White
            Write-Host "  • Domain Controller unreachable" -ForegroundColor White
            Write-Host "  • Incorrect domain name" -ForegroundColor White
            Write-Host "  • Network connectivity issues" -ForegroundColor White
            Write-Host ""
            
            $retry = Read-Host "Try again? (Y/N)"
            if ($retry -ne "Y" -and $retry -ne "y") {
                Write-Host "Exiting..." -ForegroundColor Red
                exit
            }
        }
    } while ($true)
}

# Function to list OUs
function Show-OUTree {
    param([string]$ParentDN = "")
    
    try {
        if ($UseADModule) {
            if ([string]::IsNullOrEmpty($ParentDN)) {
                $ParentDN = (Get-ADDomain -Server $Global:DomainController -Credential $Global:Credential).DistinguishedName
            }
            
            $OUs = Get-ADOrganizationalUnit -Filter * -SearchBase $ParentDN -Server $Global:DomainController -Credential $Global:Credential | Sort-Object Name
            
            Write-Host "`nOU Structure:" -ForegroundColor Cyan
            Write-Host "=============" -ForegroundColor Cyan
            
            foreach ($OU in $OUs) {
                $level = ($OU.DistinguishedName -split ",OU=").Count - 1
                $indent = "  " * $level
                Write-Host "$indent+ $($OU.Name)" -ForegroundColor Yellow
                Write-Host "$indent  DN: $($OU.DistinguishedName)" -ForegroundColor Gray
            }
        } else {
            # Implementation using DirectorySearcher for Samba
            $searcher = New-Object DirectoryServices.DirectorySearcher
            $searcher.SearchRoot = "LDAP://$Global:DomainController/DC=$($Global:Domain.Replace('.', ',DC='))"
            $searcher.Filter = "(objectClass=organizationalUnit)"
            $searcher.PageSize = 1000
            
            $results = $searcher.FindAll()
            
            Write-Host "`nOU Structure:" -ForegroundColor Cyan
            Write-Host "=============" -ForegroundColor Cyan
            
            foreach ($result in $results) {
                $ou = $result.Properties["distinguishedname"][0]
                $name = $result.Properties["name"][0]
                $level = ($ou -split ",OU=").Count - 1
                $indent = "  " * $level
                Write-Host "$indent+ $name" -ForegroundColor Yellow
                Write-Host "$indent  DN: $ou" -ForegroundColor Gray
            }
        }
    } catch {
        Write-Host "Error listing OUs: $($_.Exception.Message)" -ForegroundColor Red
    }
}

# Function to create user
function New-DomainUser {
    param(
        [Parameter(Mandatory=$true)]
        [string]$UserName,
        [Parameter(Mandatory=$true)]
        [string]$Password,
        [Parameter(Mandatory=$true)]
        [string]$OrganizationalUnit,
        [string]$FirstName = "",
        [string]$LastName = "",
        [string]$Email = "",
        [string]$Description = ""
    )
    
    try {
        if ($UseADModule) {
            $SecurePassword = ConvertTo-SecureString $Password -AsPlainText -Force
            
            $UserParams = @{
                Name = $UserName
                SamAccountName = $UserName
                UserPrincipalName = "$UserName@$Global:Domain"
                Path = $OrganizationalUnit
                AccountPassword = $SecurePassword
                Enabled = $true
                Server = $Global:DomainController
                Credential = $Global:Credential
            }
            
            if ($FirstName) { $UserParams.GivenName = $FirstName }
            if ($LastName) { $UserParams.Surname = $LastName }
            if ($Email) { $UserParams.EmailAddress = $Email }
            if ($Description) { $UserParams.Description = $Description }
            
            New-ADUser @UserParams
            Write-Host "User $UserName created successfully!" -ForegroundColor Green
        } else {
            # Implementation for Samba using DirectoryEntry
            $userDN = "CN=$UserName,$OrganizationalUnit"
            $connection = New-Object DirectoryServices.DirectoryEntry("LDAP://$Global:DomainController/$OrganizationalUnit", $Global:Credential.UserName, $Global:Credential.GetNetworkCredential().Password)
            
            $newUser = $connection.Children.Add("CN=$UserName", "user")
            $newUser.Properties["sAMAccountName"].Value = $UserName
            $newUser.Properties["userPrincipalName"].Value = "$UserName@$Global:Domain"
            $newUser.Properties["unicodePwd"].Value = [System.Text.Encoding]::Unicode.GetBytes("`"$Password`"")
            $newUser.Properties["userAccountControl"].Value = 512 # Normal account
            
            if ($FirstName) { $newUser.Properties["givenName"].Value = $FirstName }
            if ($LastName) { $newUser.Properties["sn"].Value = $LastName }
            if ($Email) { $newUser.Properties["mail"].Value = $Email }
            if ($Description) { $newUser.Properties["description"].Value = $Description }
            
            $newUser.CommitChanges()
            Write-Host "User $UserName created successfully!" -ForegroundColor Green
        }
    } catch {
        Write-Host "Error creating user: $($_.Exception.Message)" -ForegroundColor Red
    }
}

# Function to list users
function Get-DomainUsers {
    param([string]$SearchBase = "")
    
    try {
        if ($UseADModule) {
            if ([string]::IsNullOrEmpty($SearchBase)) {
                $SearchBase = (Get-ADDomain -Server $Global:DomainController -Credential $Global:Credential).DistinguishedName
            }
            
            $Users = Get-ADUser -Filter * -SearchBase $SearchBase -Properties DisplayName, EmailAddress, LastLogonDate, Enabled -Server $Global:DomainController -Credential $Global:Credential | Sort-Object Name
            
            Write-Host "`nUsers found:" -ForegroundColor Cyan
            Write-Host "============" -ForegroundColor Cyan
            
            foreach ($User in $Users) {
                $status = if ($User.Enabled) { "Active" } else { "Disabled" }
                $lastLogon = if ($User.LastLogonDate) { $User.LastLogonDate.ToString("dd/MM/yyyy HH:mm") } else { "Never" }
                
                Write-Host "Name: $($User.Name)" -ForegroundColor Yellow
                Write-Host "  Login: $($User.SamAccountName)" -ForegroundColor White
                Write-Host "  Email: $($User.EmailAddress)" -ForegroundColor White
                Write-Host "  Status: $status" -ForegroundColor $(if ($User.Enabled) { "Green" } else { "Red" })
                Write-Host "  Last Logon: $lastLogon" -ForegroundColor White
                Write-Host "  DN: $($User.DistinguishedName)" -ForegroundColor Gray
                Write-Host ""
            }
        } else {
            # Implementation for Samba
            $searcher = New-Object DirectoryServices.DirectorySearcher
            $baseSearch = if ([string]::IsNullOrEmpty($SearchBase)) { "DC=$($Global:Domain.Replace('.', ',DC='))" } else { $SearchBase }
            $searcher.SearchRoot = "LDAP://$Global:DomainController/$baseSearch"
            $searcher.Filter = "(&(objectClass=user)(!(objectClass=computer)))"
            $searcher.PageSize = 1000
            
            $results = $searcher.FindAll()
            
            Write-Host "`nUsers found:" -ForegroundColor Cyan
            Write-Host "============" -ForegroundColor Cyan
            
            foreach ($result in $results) {
                $name = $result.Properties["name"][0]
                $sam = $result.Properties["samaccountname"][0]
                $mail = if ($result.Properties["mail"]) { $result.Properties["mail"][0] } else { "N/A" }
                $dn = $result.Properties["distinguishedname"][0]
                
                Write-Host "Name: $name" -ForegroundColor Yellow
                Write-Host "  Login: $sam" -ForegroundColor White
                Write-Host "  Email: $mail" -ForegroundColor White
                Write-Host "  DN: $dn" -ForegroundColor Gray
                Write-Host ""
            }
        }
    } catch {
        Write-Host "Error listing users: $($_.Exception.Message)" -ForegroundColor Red
    }
}

# Function to change password
function Set-UserPassword {
    param(
        [Parameter(Mandatory=$true)]
        [string]$UserName,
        [Parameter(Mandatory=$true)]
        [string]$NewPassword
    )
    
    try {
        if ($UseADModule) {
            $SecurePassword = ConvertTo-SecureString $NewPassword -AsPlainText -Force
            Set-ADAccountPassword -Identity $UserName -NewPassword $SecurePassword -Reset -Server $Global:DomainController -Credential $Global:Credential
            Write-Host "Password for user $UserName changed successfully!" -ForegroundColor Green
        } else {
            # Implementation for Samba
            $searcher = New-Object DirectoryServices.DirectorySearcher
            $searcher.SearchRoot = "LDAP://$Global:DomainController/DC=$($Global:Domain.Replace('.', ',DC='))"
            $searcher.Filter = "(&(objectClass=user)(sAMAccountName=$UserName))"
            
            $result = $searcher.FindOne()
            if ($result) {
                $userEntry = $result.GetDirectoryEntry()
                $userEntry.psbase.username = $Global:Credential.UserName
                $userEntry.psbase.password = $Global:Credential.GetNetworkCredential().Password
                $userEntry.Properties["unicodePwd"].Value = [System.Text.Encoding]::Unicode.GetBytes("`"$NewPassword`"")
                $userEntry.CommitChanges()
                Write-Host "Password for user $UserName changed successfully!" -ForegroundColor Green
            } else {
                Write-Host "User $UserName not found!" -ForegroundColor Red
            }
        }
    } catch {
        Write-Host "Error changing password: $($_.Exception.Message)" -ForegroundColor Red
    }
}

# Function to unlock account
function Unlock-UserAccount {
    param(
        [Parameter(Mandatory=$true)]
        [string]$UserName
    )
    
    try {
        if ($UseADModule) {
            Unlock-ADAccount -Identity $UserName -Server $Global:DomainController -Credential $Global:Credential
            Enable-ADAccount -Identity $UserName -Server $Global:DomainController -Credential $Global:Credential
            Write-Host "User account $UserName unlocked successfully!" -ForegroundColor Green
        } else {
            # Implementation for Samba
            $searcher = New-Object DirectoryServices.DirectorySearcher
            $searcher.SearchRoot = "LDAP://$Global:DomainController/DC=$($Global:Domain.Replace('.', ',DC='))"
            $searcher.Filter = "(&(objectClass=user)(sAMAccountName=$UserName))"
            
            $result = $searcher.FindOne()
            if ($result) {
                $userEntry = $result.GetDirectoryEntry()
                $userEntry.psbase.username = $Global:Credential.UserName
                $userEntry.psbase.password = $Global:Credential.GetNetworkCredential().Password
                $userEntry.Properties["userAccountControl"].Value = 512 # Normal account
                $userEntry.Properties["lockoutTime"].Value = 0
                $userEntry.CommitChanges()
                Write-Host "User account $UserName unlocked successfully!" -ForegroundColor Green
            } else {
                Write-Host "User $UserName not found!" -ForegroundColor Red
            }
        }
    } catch {
        Write-Host "Error unlocking account: $($_.Exception.Message)" -ForegroundColor Red
    }
}

# Function to add user to group
function Add-UserToGroup {
    param(
        [Parameter(Mandatory=$true)]
        [string]$UserName,
        [Parameter(Mandatory=$true)]
        [string]$GroupName
    )
    
    try {
        if ($UseADModule) {
            Add-ADGroupMember -Identity $GroupName -Members $UserName -Server $Global:DomainController -Credential $Global:Credential
            Write-Host "User $UserName added to group $GroupName successfully!" -ForegroundColor Green
        } else {
            # Implementation for Samba
            $userSearcher = New-Object DirectoryServices.DirectorySearcher
            $userSearcher.SearchRoot = "LDAP://$Global:DomainController/DC=$($Global:Domain.Replace('.', ',DC='))"
            $userSearcher.Filter = "(&(objectClass=user)(sAMAccountName=$UserName))"
            
            $groupSearcher = New-Object DirectoryServices.DirectorySearcher
            $groupSearcher.SearchRoot = "LDAP://$Global:DomainController/DC=$($Global:Domain.Replace('.', ',DC='))"
            $groupSearcher.Filter = "(&(objectClass=group)(sAMAccountName=$GroupName))"
            
            $userResult = $userSearcher.FindOne()
            $groupResult = $groupSearcher.FindOne()
            
            if ($userResult -and $groupResult) {
                $groupEntry = $groupResult.GetDirectoryEntry()
                $groupEntry.psbase.username = $Global:Credential.UserName
                $groupEntry.psbase.password = $Global:Credential.GetNetworkCredential().Password
                $groupEntry.Properties["member"].Add($userResult.Properties["distinguishedname"][0])
                $groupEntry.CommitChanges()
                Write-Host "User $UserName added to group $GroupName successfully!" -ForegroundColor Green
            } else {
                Write-Host "
