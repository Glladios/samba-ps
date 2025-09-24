# ==========================================
# Gerenciador de Active Directory PowerShell
# Compatible com Samba AD e Microsoft AD
# ==========================================

# Importar módulo ActiveDirectory se disponível
try {
    Import-Module ActiveDirectory -ErrorAction Stop
    $UseADModule = $true
    Write-Host "Módulo ActiveDirectory carregado com sucesso!" -ForegroundColor Green
} catch {
    Write-Host "Módulo ActiveDirectory não encontrado. Usando comandos LDAP diretos." -ForegroundColor Yellow
    $UseADModule = $false
}

# Variáveis globais
$Global:Domain = ""
$Global:DomainController = ""
$Global:Credential = $null

# Função para conectar ao domínio
function Connect-ToDomain {
    param(
        [string]$DomainName,
        [string]$DCServer
    )
    
    try {
        $Global:Domain = $DomainName
        $Global:DomainController = $DCServer
        
        # Solicitar credenciais
        $Global:Credential = Get-Credential -Message "Insira as credenciais de administrador do domínio $DomainName"
        
        # Testar conexão
        if ($UseADModule) {
            $testOU = Get-ADOrganizationalUnit -Filter "Name -eq 'Users'" -Server $DCServer -Credential $Global:Credential -ErrorAction Stop
            Write-Host "Conectado ao domínio $DomainName com sucesso!" -ForegroundColor Green
        } else {
            # Teste usando DirectorySearcher para compatibilidade com Samba
            $searcher = New-Object DirectoryServices.DirectorySearcher
            $searcher.SearchRoot = "LDAP://$DCServer/DC=$($DomainName.Replace('.', ',DC='))"
            $searcher.Filter = "(objectClass=organizationalUnit)"
            $result = $searcher.FindOne()
            if ($result) {
                Write-Host "Conectado ao domínio $DomainName com sucesso!" -ForegroundColor Green
            }
        }
        
        return $true
    } catch {
        Write-Host "Erro ao conectar ao domínio: $($_.Exception.Message)" -ForegroundColor Red
        return $false
    }
}

# Função para listar OUs
function Show-OUTree {
    param([string]$ParentDN = "")
    
    try {
        if ($UseADModule) {
            if ([string]::IsNullOrEmpty($ParentDN)) {
                $ParentDN = (Get-ADDomain -Server $Global:DomainController -Credential $Global:Credential).DistinguishedName
            }
            
            $OUs = Get-ADOrganizationalUnit -Filter * -SearchBase $ParentDN -Server $Global:DomainController -Credential $Global:Credential | Sort-Object Name
            
            Write-Host "`nEstrutura de OUs:" -ForegroundColor Cyan
            Write-Host "==================" -ForegroundColor Cyan
            
            foreach ($OU in $OUs) {
                $level = ($OU.DistinguishedName -split ",OU=").Count - 1
                $indent = "  " * $level
                Write-Host "$indent+ $($OU.Name)" -ForegroundColor Yellow
                Write-Host "$indent  DN: $($OU.DistinguishedName)" -ForegroundColor Gray
            }
        } else {
            # Implementação usando DirectorySearcher para Samba
            $searcher = New-Object DirectoryServices.DirectorySearcher
            $searcher.SearchRoot = "LDAP://$Global:DomainController/DC=$($Global:Domain.Replace('.', ',DC='))"
            $searcher.Filter = "(objectClass=organizationalUnit)"
            $searcher.PageSize = 1000
            
            $results = $searcher.FindAll()
            
            Write-Host "`nEstrutura de OUs:" -ForegroundColor Cyan
            Write-Host "==================" -ForegroundColor Cyan
            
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
        Write-Host "Erro ao listar OUs: $($_.Exception.Message)" -ForegroundColor Red
    }
}

# Função para criar usuário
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
            Write-Host "Usuário $UserName criado com sucesso!" -ForegroundColor Green
        } else {
            # Implementação para Samba usando DirectoryEntry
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
            Write-Host "Usuário $UserName criado com sucesso!" -ForegroundColor Green
        }
    } catch {
        Write-Host "Erro ao criar usuário: $($_.Exception.Message)" -ForegroundColor Red
    }
}

# Função para listar usuários
function Get-DomainUsers {
    param([string]$SearchBase = "")
    
    try {
        if ($UseADModule) {
            if ([string]::IsNullOrEmpty($SearchBase)) {
                $SearchBase = (Get-ADDomain -Server $Global:DomainController -Credential $Global:Credential).DistinguishedName
            }
            
            $Users = Get-ADUser -Filter * -SearchBase $SearchBase -Properties DisplayName, EmailAddress, LastLogonDate, Enabled -Server $Global:DomainController -Credential $Global:Credential | Sort-Object Name
            
            Write-Host "`nUsuários encontrados:" -ForegroundColor Cyan
            Write-Host "=====================" -ForegroundColor Cyan
            
            foreach ($User in $Users) {
                $status = if ($User.Enabled) { "Ativo" } else { "Desabilitado" }
                $lastLogon = if ($User.LastLogonDate) { $User.LastLogonDate.ToString("dd/MM/yyyy HH:mm") } else { "Nunca" }
                
                Write-Host "Nome: $($User.Name)" -ForegroundColor Yellow
                Write-Host "  Login: $($User.SamAccountName)" -ForegroundColor White
                Write-Host "  Email: $($User.EmailAddress)" -ForegroundColor White
                Write-Host "  Status: $status" -ForegroundColor $(if ($User.Enabled) { "Green" } else { "Red" })
                Write-Host "  Último Logon: $lastLogon" -ForegroundColor White
                Write-Host "  DN: $($User.DistinguishedName)" -ForegroundColor Gray
                Write-Host ""
            }
        } else {
            # Implementação para Samba
            $searcher = New-Object DirectoryServices.DirectorySearcher
            $baseSearch = if ([string]::IsNullOrEmpty($SearchBase)) { "DC=$($Global:Domain.Replace('.', ',DC='))" } else { $SearchBase }
            $searcher.SearchRoot = "LDAP://$Global:DomainController/$baseSearch"
            $searcher.Filter = "(&(objectClass=user)(!(objectClass=computer)))"
            $searcher.PageSize = 1000
            
            $results = $searcher.FindAll()
            
            Write-Host "`nUsuários encontrados:" -ForegroundColor Cyan
            Write-Host "=====================" -ForegroundColor Cyan
            
            foreach ($result in $results) {
                $name = $result.Properties["name"][0]
                $sam = $result.Properties["samaccountname"][0]
                $mail = if ($result.Properties["mail"]) { $result.Properties["mail"][0] } else { "N/A" }
                $dn = $result.Properties["distinguishedname"][0]
                
                Write-Host "Nome: $name" -ForegroundColor Yellow
                Write-Host "  Login: $sam" -ForegroundColor White
                Write-Host "  Email: $mail" -ForegroundColor White
                Write-Host "  DN: $dn" -ForegroundColor Gray
                Write-Host ""
            }
        }
    } catch {
        Write-Host "Erro ao listar usuários: $($_.Exception.Message)" -ForegroundColor Red
    }
}

# Função para alterar senha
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
            Write-Host "Senha do usuário $UserName alterada com sucesso!" -ForegroundColor Green
        } else {
            # Implementação para Samba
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
                Write-Host "Senha do usuário $UserName alterada com sucesso!" -ForegroundColor Green
            } else {
                Write-Host "Usuário $UserName não encontrado!" -ForegroundColor Red
            }
        }
    } catch {
        Write-Host "Erro ao alterar senha: $($_.Exception.Message)" -ForegroundColor Red
    }
}

# Função para desbloquear conta
function Unlock-UserAccount {
    param(
        [Parameter(Mandatory=$true)]
        [string]$UserName
    )
    
    try {
        if ($UseADModule) {
            Unlock-ADAccount -Identity $UserName -Server $Global:DomainController -Credential $Global:Credential
            Enable-ADAccount -Identity $UserName -Server $Global:DomainController -Credential $Global:Credential
            Write-Host "Conta do usuário $UserName desbloqueada com sucesso!" -ForegroundColor Green
        } else {
            # Implementação para Samba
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
                Write-Host "Conta do usuário $UserName desbloqueada com sucesso!" -ForegroundColor Green
            } else {
                Write-Host "Usuário $UserName não encontrado!" -ForegroundColor Red
            }
        }
    } catch {
        Write-Host "Erro ao desbloquear conta: $($_.Exception.Message)" -ForegroundColor Red
    }
}

# Função para adicionar usuário a grupo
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
            Write-Host "Usuário $UserName adicionado ao grupo $GroupName com sucesso!" -ForegroundColor Green
        } else {
            # Implementação para Samba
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
                Write-Host "Usuário $UserName adicionado ao grupo $GroupName com sucesso!" -ForegroundColor Green
            } else {
                Write-Host "Usuário ou grupo não encontrado!" -ForegroundColor Red
            }
        }
    } catch {
        Write-Host "Erro ao adicionar usuário ao grupo: $($_.Exception.Message)" -ForegroundColor Red
    }
}

# Função para remover usuário
function Remove-DomainUser {
    param(
        [Parameter(Mandatory=$true)]
        [string]$UserName
    )
    
    $confirm = Read-Host "Tem certeza que deseja excluir o usuário $UserName? (S/N)"
    if ($confirm -ne "S" -and $confirm -ne "s") {
        Write-Host "Operação cancelada." -ForegroundColor Yellow
        return
    }
    
    try {
        if ($UseADModule) {
            Remove-ADUser -Identity $UserName -Server $Global:DomainController -Credential $Global:Credential -Confirm:$false
            Write-Host "Usuário $UserName removido com sucesso!" -ForegroundColor Green
        } else {
            # Implementação para Samba
            $searcher = New-Object DirectoryServices.DirectorySearcher
            $searcher.SearchRoot = "LDAP://$Global:DomainController/DC=$($Global:Domain.Replace('.', ',DC='))"
            $searcher.Filter = "(&(objectClass=user)(sAMAccountName=$UserName))"
            
            $result = $searcher.FindOne()
            if ($result) {
                $parentEntry = $result.GetDirectoryEntry().Parent
                $parentEntry.psbase.username = $Global:Credential.UserName
                $parentEntry.psbase.password = $Global:Credential.GetNetworkCredential().Password
                $parentEntry.Children.Remove($result.GetDirectoryEntry())
                Write-Host "Usuário $UserName removido com sucesso!" -ForegroundColor Green
            } else {
                Write-Host "Usuário $UserName não encontrado!" -ForegroundColor Red
            }
        }
    } catch {
        Write-Host "Erro ao remover usuário: $($_.Exception.Message)" -ForegroundColor Red
    }
}

# Função para mover usuário entre OUs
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
            Write-Host "Usuário $UserName movido para $TargetOU com sucesso!" -ForegroundColor Green
        } else {
            Write-Host "Função de mover usuário requer módulo ActiveDirectory." -ForegroundColor Yellow
        }
    } catch {
        Write-Host "Erro ao mover usuário: $($_.Exception.Message)" -ForegroundColor Red
    }
}

# Função para listar computadores
function Get-DomainComputers {
    try {
        if ($UseADModule) {
            $Computers = Get-ADComputer -Filter * -Properties LastLogonDate, OperatingSystem -Server $Global:DomainController -Credential $Global:Credential | Sort-Object Name
            
            Write-Host "`nComputadores encontrados:" -ForegroundColor Cyan
            Write-Host "=========================" -ForegroundColor Cyan
            
            foreach ($Computer in $Computers) {
                $lastLogon = if ($Computer.LastLogonDate) { $Computer.LastLogonDate.ToString("dd/MM/yyyy HH:mm") } else { "Nunca" }
                $os = if ($Computer.OperatingSystem) { $Computer.OperatingSystem } else { "N/A" }
                
                Write-Host "Nome: $($Computer.Name)" -ForegroundColor Yellow
                Write-Host "  SO: $os" -ForegroundColor White
                Write-Host "  Último Logon: $lastLogon" -ForegroundColor White
                Write-Host "  DN: $($Computer.DistinguishedName)" -ForegroundColor Gray
                Write-Host ""
            }
        } else {
            # Implementação para Samba
            $searcher = New-Object DirectoryServices.DirectorySearcher
            $searcher.SearchRoot = "LDAP://$Global:DomainController/DC=$($Global:Domain.Replace('.', ',DC='))"
            $searcher.Filter = "(objectClass=computer)"
            $searcher.PageSize = 1000
            
            $results = $searcher.FindAll()
            
            Write-Host "`nComputadores encontrados:" -ForegroundColor Cyan
            Write-Host "=========================" -ForegroundColor Cyan
            
            foreach ($result in $results) {
                $name = $result.Properties["name"][0]
                $dn = $result.Properties["distinguishedname"][0]
                $os = if ($result.Properties["operatingsystem"]) { $result.Properties["operatingsystem"][0] } else { "N/A" }
                
                Write-Host "Nome: $name" -ForegroundColor Yellow
                Write-Host "  SO: $os" -ForegroundColor White
                Write-Host "  DN: $dn" -ForegroundColor Gray
                Write-Host ""
            }
        }
    } catch {
        Write-Host "Erro ao listar computadores: $($_.Exception.Message)" -ForegroundColor Red
    }
}

# Menu principal
function Show-MainMenu {
    do {
        Clear-Host
        Write-Host "==========================================" -ForegroundColor Cyan
        Write-Host "    GERENCIADOR DE ACTIVE DIRECTORY      " -ForegroundColor Cyan
        Write-Host "==========================================" -ForegroundColor Cyan
        Write-Host ""
        
        if ([string]::IsNullOrEmpty($Global:Domain)) {
            Write-Host "Status: Não conectado" -ForegroundColor Red
        } else {
            Write-Host "Domínio: $Global:Domain" -ForegroundColor Green
            Write-Host "DC: $Global:DomainController" -ForegroundColor Green
        }
        
        Write-Host ""
        Write-Host "1.  Conectar ao Domínio" -ForegroundColor Yellow
        Write-Host "2.  Listar Estrutura de OUs" -ForegroundColor Yellow
        Write-Host "3.  Listar Usuários" -ForegroundColor Yellow
        Write-Host "4.  Criar Usuário" -ForegroundColor Yellow
        Write-Host "5.  Alterar Senha de Usuário" -ForegroundColor Yellow
        Write-Host "6.  Desbloquear Conta de Usuário" -ForegroundColor Yellow
        Write-Host "7.  Adicionar Usuário a Grupo" -ForegroundColor Yellow
        Write-Host "8.  Remover Usuário" -ForegroundColor Yellow
        Write-Host "9.  Mover Usuário entre OUs" -ForegroundColor Yellow
        Write-Host "10. Listar Computadores" -ForegroundColor Yellow
        Write-Host "0.  Sair" -ForegroundColor Red
        Write-Host ""
        
        $choice = Read-Host "Escolha uma opção"
        
        switch ($choice) {
            "1" {
                $domain = Read-Host "Digite o nome do domínio (ex: empresa.local)"
                $dc = Read-Host "Digite o IP/nome do Domain Controller"
                Connect-ToDomain -DomainName $domain -DCServer $dc
                Read-Host "Pressione Enter para continuar"
            }
            "2" {
                if ([string]::IsNullOrEmpty($Global:Domain)) {
                    Write-Host "Você precisa se conectar ao domínio primeiro!" -ForegroundColor Red
                } else {
                    Show-OUTree
                }
                Read-Host "Pressione Enter para continuar"
            }
            "3" {
                if ([string]::IsNullOrEmpty($Global:Domain)) {
                    Write-Host "Você precisa se conectar ao domínio primeiro!" -ForegroundColor Red
                } else {
                    $searchBase = Read-Host "Digite a OU base para pesquisa (deixe vazio para pesquisar em todo o domínio)"
                    Get-DomainUsers -SearchBase $searchBase
                }
                Read-Host "Pressione Enter para continuar"
            }
            "4" {
                if ([string]::IsNullOrEmpty($Global:Domain)) {
                    Write-Host "Você precisa se conectar ao domínio primeiro!" -ForegroundColor Red
                } else {
                    $userName = Read-Host "Nome do usuário (login)"
                    $password = Read-Host "Senha inicial" -AsSecureString
                    $password = [Runtime.InteropServices.Marshal]::PtrToStringAuto([Runtime.InteropServices.Marshal]::SecureStringToBSTR($password))
                    $ou = Read-Host "OU de destino (DN completo)"
                    $firstName = Read-Host "Primeiro nome (opcional)"
                    $lastName = Read-Host "Sobrenome (opcional)"
                    $email = Read-Host "Email (opcional)"
                    $description = Read-Host "Descrição (opcional)"
                    
                    New-DomainUser -UserName $userName -Password $password -OrganizationalUnit $ou -FirstName $firstName -LastName $lastName -Email $email -Description $description
                }
                Read-Host "Pressione Enter para continuar"
            }
            "5" {
                if ([string]::IsNullOrEmpty($Global:Domain)) {
                    Write-Host "Você precisa se conectar ao domínio primeiro!" -ForegroundColor Red
                } else {
                    $userName = Read-Host "Nome do usuário"
                    $newPassword = Read-Host "Nova senha" -AsSecureString
                    $newPassword = [Runtime.InteropServices.Marshal]::PtrToStringAuto([Runtime.InteropServices.Marshal]::SecureStringToBSTR($newPassword))
                    
                    Set-UserPassword -UserName $userName -NewPassword $newPassword
                }
                Read-Host "Pressione Enter para continuar"
            }
            "6" {
                if ([string]::IsNullOrEmpty($Global:Domain)) {
                    Write-Host "Você precisa se conectar ao domínio primeiro!" -ForegroundColor Red
                } else {
                    $userName = Read-Host "Nome do usuário"
                    Unlock-UserAccount -UserName $userName
                }
                Read-Host "Pressione Enter para continuar"
            }
            "7" {
                if ([string]::IsNullOrEmpty($Global:Domain)) {
                    Write-Host "Você precisa se conectar ao domínio primeiro!" -ForegroundColor Red
                } else {
                    $userName = Read-Host "Nome do usuário"
                    $groupName = Read-Host "Nome do grupo"
                    Add-UserToGroup -UserName $userName -GroupName $groupName
                }
                Read-Host "Pressione Enter para continuar"
            }
            "8" {
                if ([string]::IsNullOrEmpty($Global:Domain)) {
                    Write-Host "Você precisa se conectar ao domínio primeiro!" -ForegroundColor Red
                } else {
                    $userName = Read-Host "Nome do usuário"
                    Remove-DomainUser -UserName $userName
                }
                Read-Host "Pressione Enter para continuar"
            }
            "9" {
                if ([string]::IsNullOrEmpty($Global:Domain)) {
                    Write-Host "Você precisa se conectar ao domínio primeiro!" -ForegroundColor Red
                } else {
                    $userName = Read-Host "Nome do usuário"
                    $targetOU = Read-Host "OU de destino (DN completo)"
                    Move-DomainUser -UserName $userName -TargetOU $targetOU
                }
                Read-Host "Pressione Enter para continuar"
            }
            "10" {
                if ([string]::IsNullOrEmpty($Global:Domain)) {
                    Write-Host "Você precisa se conectar ao domínio primeiro!" -ForegroundColor Red
                } else {
                    Get-DomainComputers
                }
                Read-Host "Pressione Enter para continuar"
            }
            "0" {
                Write-Host "Saindo..." -ForegroundColor Green
                break
            }
            default {
                Write-Host "Opção inválida!" -ForegroundColor Red
                Read-Host "Pressione Enter para continuar"
            }
        }
    } while ($true)
}

# Iniciar aplicação
Show-MainMenu
