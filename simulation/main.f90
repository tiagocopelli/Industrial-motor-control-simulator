program simulador_motor
    use, intrinsic :: iso_c_binding
    use, intrinsic :: ieee_arithmetic, only: ieee_is_finite
    use, intrinsic :: iso_fortran_env, only: error_unit
    use modelo_motor
    use api_motor
    implicit none
    type(parametros_motor_t), target :: parametros
    real(c_double) :: ciclo_ativo = 50.0_c_double, duracao = 10.0_c_double
    real(c_double) :: tempo_s, dt
    real(c_double), target :: rpm, corrente, torque
    character(len=4096) :: argumento, valor, caminho_saida = 'motor_simulation.csv'
    integer :: i, quantidade, ios, unit, passo, passos
    integer(c_int) :: status

    quantidade = command_argument_count()
    i = 1
    do while (i <= quantidade)
        call get_command_argument(i, argumento, status=ios)
        if (ios /= 0) call falhar('Argumento muito longo.')
        if (trim(argumento) == '--ajuda') then
            print '(a)', 'Uso: simulador_motor.exe [--ciclo-ativo 50] [--carga 0] [--duracao 10] [--saida motor_simulation.csv]'
            stop
        end if
        if (i == quantidade) call falhar('Valor da opção ausente.')
        call get_command_argument(i + 1, valor, status=ios)
        if (ios /= 0) call falhar('Argumento muito longo.')
        select case (trim(argumento))
        case ('--ciclo-ativo')
            call numero(valor, ciclo_ativo)
        case ('--carga')
            call numero(valor, parametros%torque_carga)
        case ('--duracao')
            call numero(valor, duracao)
        case ('--saida')
            if (len_trim(valor) == 0) call falhar('Caminho de saída vazio.')
            caminho_saida = valor
        case default
            call falhar('Opção desconhecida: '//trim(argumento))
        end select
        i = i + 2
    end do
    if (ciclo_ativo < 0 .or. ciclo_ativo > 100) call falhar('O ciclo ativo deve estar entre 0 e 100 por cento.')
    if (duracao <= 0 .or. duracao > 3600) call falhar('A duração deve ser maior que zero e no máximo 3600 segundos.')
    status = motor_inicializar(c_loc(parametros))
    if (status /= MOTOR_OK) call falhar('Parâmetros do motor inválidos.')
    open(newunit=unit, file=trim(caminho_saida), status='replace', action='write', &
         form='formatted', decimal='point', iostat=ios)
    if (ios /= 0) call falhar('Não foi possível abrir a saída CSV.')
    write(unit, '(a)', iostat=ios) 'tempo_s,ciclo_ativo_pct,velocidade_rpm,corrente_a,torque_nm,torque_carga_nm'
    if (ios /= 0) call falhar('Não foi possível escrever o cabeçalho CSV.')
    tempo_s = 0
    call registrar()
    passos = ceiling(duracao / MOTOR_PERIODO_NOMINAL)
    do passo = 1, passos
        dt = min(MOTOR_PERIODO_NOMINAL, duracao - tempo_s)
        if (dt <= 0) exit
        status = motor_avancar(ciclo_ativo, dt)
        if (status /= MOTOR_OK) then
            write(error_unit, '(a,i0)') 'A integração falhou com o código ', status
            error stop 1
        end if
        tempo_s = min(real(passo, c_double) * MOTOR_PERIODO_NOMINAL, duracao)
        call registrar()
    end do
    close(unit, iostat=ios)
    if (ios /= 0) call falhar('Não foi possível fechar a saída CSV.')
    print '(a)', 'Simulação concluída: '//trim(caminho_saida)
contains
    subroutine falhar(mensagem)
        character(len=*), intent(in) :: mensagem
        write(error_unit, '(a)') trim(mensagem)
        error stop 1
    end subroutine

    subroutine numero(texto, resultado)
        character(len=*), intent(in) :: texto
        real(c_double), intent(out) :: resultado
        integer :: code
        if (len_trim(texto) == 0) call falhar('Número vazio.')
        if (scan(trim(texto), ' ,/'//achar(9)) /= 0) call falhar('Era esperado um argumento numérico.')
        read(texto, *, iostat=code) resultado
        if (code /= 0) call falhar('Número inválido: '//trim(texto))
        if (.not. ieee_is_finite(resultado)) call falhar('Os números devem ser finitos.')
    end subroutine

    subroutine registrar()
        status = motor_ler_rpm(c_loc(rpm))
        if (status /= MOTOR_OK) call falhar('RPM indisponível.')
        status = motor_ler_corrente(c_loc(corrente))
        if (status /= MOTOR_OK) call falhar('Corrente indisponível.')
        status = motor_ler_torque(c_loc(torque))
        if (status /= MOTOR_OK) call falhar('Torque indisponível.')
        write(unit, '(6(es24.16e3,:,","))', decimal='point', iostat=ios) &
            tempo_s, ciclo_ativo, rpm, corrente, torque, parametros%torque_carga
        if (ios /= 0) call falhar('Não foi possível escrever os dados CSV.')
    end subroutine
end program
