program test_motor_model
    use, intrinsic :: iso_c_binding
    use, intrinsic :: ieee_arithmetic
    use modelo_motor
    use api_motor
    use integrador_rk4
    implicit none
    integer :: checks = 0
    call test_api_initial()
    call test_initial_and_zero()
    call test_dynamics()
    call test_invalid()
    call test_convergence()
    call test_solver()
    print '(a,i0,a)', 'Todas as ', checks, ' verificações Fortran do motor aprovadas.'
contains
    subroutine require(condition, mensagem)
        logical, intent(in) :: condition
        character(len=*), intent(in) :: mensagem
        checks = checks + 1
        if (.not. condition) then
            print '(a)', 'FALHOU: '//mensagem
            error stop 1
        end if
    end subroutine

    subroutine close_to(actual, expected, tolerance, mensagem)
        real(c_double), intent(in) :: actual, expected, tolerance
        character(len=*), intent(in) :: mensagem
        call require(ieee_is_finite(actual), mensagem//' finito')
        call require(abs(actual - expected) <= tolerance, mensagem)
    end subroutine

    subroutine simulate(motor, ciclo_ativo, seconds)
        type(modelo_motor_t), intent(inout) :: motor
        real(c_double), intent(in) :: ciclo_ativo, seconds
        integer(c_int) :: status
        integer :: i
        do i = 1, nint(seconds / MOTOR_PERIODO_NOMINAL)
            call modelo_avancar(motor, ciclo_ativo, MOTOR_PERIODO_NOMINAL, status)
            call require(status == MOTOR_OK, 'simulation passo')
        end do
    end subroutine

    subroutine test_api_initial()
        real(c_double), target :: valor
        character(kind=c_char), target :: version(6)
        type(parametros_motor_t), target :: p
        valor = 123
        call require(motor_ler_rpm(c_loc(valor)) == MOTOR_NAO_INICIALIZADO, 'API initially uninitialized')
        call close_to(valor, 123.0_c_double, 0.0_c_double, 'getter falha leaves saída inalterado')
        call require(motor_reiniciar() == MOTOR_NAO_INICIALIZADO, 'reiniciar antes init')
        call require(motor_avancar(50.0_c_double, 0.02_c_double) == MOTOR_NAO_INICIALIZADO, 'passo antes init')
        call require(motor_ler_rpm(c_null_ptr) == MOTOR_ARGUMENTO_INVALIDO, 'null getter')
        call require(motor_ler_versao(c_null_ptr, 6_c_size_t) == MOTOR_ARGUMENTO_INVALIDO, 'null versão')
        call require(motor_ler_versao(c_loc(version), 5_c_size_t) == MOTOR_MEMORIA_INSUFICIENTE, 'curto versão')
        call require(motor_ler_versao(c_loc(version), 6_c_size_t) == MOTOR_OK, 'versão antes init')
        call require(version(6) == c_null_char, 'versão terminator')
        call require(motor_inicializar(c_null_ptr) == MOTOR_OK, 'padrão init')
        call require(motor_ler_corrente(c_loc(valor)) == MOTOR_OK, 'corrente exportar')
        call require(motor_ler_torque(c_loc(valor)) == MOTOR_OK, 'torque exportar')
        call require(motor_definir_carga(0.1_c_double) == MOTOR_OK, 'carga exportar')
        call require(motor_avancar(50.0_c_double, 0.02_c_double) == MOTOR_OK, 'passo exportar')
        call require(motor_reiniciar() == MOTOR_OK, 'reiniciar exportar')
        p%resistencia = -1
        call require(motor_inicializar(c_loc(p)) == MOTOR_ARGUMENTO_INVALIDO, 'bad API parâmetros')
    end subroutine

    subroutine test_initial_and_zero()
        type(modelo_motor_t) :: m
        type(parametros_motor_t) :: p
        integer(c_int) :: status
        call modelo_avancar(m, 0.0_c_double, 0.02_c_double, status)
        call require(status == MOTOR_NAO_INICIALIZADO, 'modelo uninitialized')
        call modelo_inicializar(m, p, status)
        call require(status == MOTOR_OK, 'padrão parameter inicialização')
        call close_to(m%corrente_a, 0.0_c_double, 0.0_c_double, 'inicial corrente')
        call close_to(modelo_rpm(m), 0.0_c_double, 0.0_c_double, 'inicial RPM')
        call close_to(modelo_torque(m), 0.0_c_double, 0.0_c_double, 'inicial torque')
        call simulate(m, 0.0_c_double, 2.0_c_double)
        call close_to(modelo_rpm(m), 0.0_c_double, 0.0_c_double, 'zero voltage stationary')
        call close_to(m%corrente_a, 0.0_c_double, 0.0_c_double, 'zero voltage corrente')
        p%tensao_nominal = 0
        call modelo_inicializar(m, p, status)
        call simulate(m, 100.0_c_double, 1.0_c_double)
        call close_to(modelo_rpm(m), 0.0_c_double, 0.0_c_double, 'zero supply stationary')
    end subroutine

    subroutine test_dynamics()
        type(modelo_motor_t) :: half, full, quarter, loaded, external
        type(parametros_motor_t) :: p
        real(c_double) :: steady_w, steady_i, previous_speed
        integer(c_int) :: status
        call modelo_inicializar(half, p, status)
        call modelo_avancar(half, 50.0_c_double, 0.02_c_double, status)
        call require(status == MOTOR_OK .and. half%corrente_a > 0 .and. half%omega_rad_s > 0, 'acceleration')
        call modelo_reiniciar(half, status)
        call modelo_inicializar(full, p, status)
        call modelo_inicializar(quarter, p, status)
        call simulate(half, 50.0_c_double, 10.0_c_double)
        call simulate(full, 100.0_c_double, 10.0_c_double)
        call simulate(quarter, 25.0_c_double, 10.0_c_double)
        call close_to(full%omega_rad_s, 2 * half%omega_rad_s, 1e-9_c_double, 'linear duty resposta cheia')
        call close_to(quarter%omega_rad_s, half%omega_rad_s / 2, 1e-9_c_double, 'linear duty resposta quarter')
        steady_w = p%constante_torque * p%tensao_nominal / &
                   (p%resistencia * p%atrito_viscoso + p%constante_torque * p%constante_fcem)
        steady_i = (p%tensao_nominal - p%constante_fcem * steady_w) / p%resistencia
        call close_to(full%omega_rad_s, steady_w, 1e-7_c_double, 'analítico no-carga velocidade')
        call close_to(full%corrente_a, steady_i, 1e-8_c_double, 'analítico no-carga corrente')
        call require(modelo_rpm(full) > 3000, 'nenhum artificial RPM clipping')
        loaded = full
        previous_speed = loaded%omega_rad_s
        call modelo_definir_carga(loaded, 0.2_c_double, status)
        call simulate(loaded, 100.0_c_double, 10.0_c_double)
        call require(loaded%omega_rad_s < previous_speed, 'carga reduces velocidade')
        call require(loaded%corrente_a > full%corrente_a, 'carga increases corrente')
        steady_w = (p%constante_torque * p%tensao_nominal - p%resistencia * 0.2_c_double) / &
                   (p%resistencia * p%atrito_viscoso + p%constante_torque * p%constante_fcem)
        call close_to(loaded%omega_rad_s, steady_w, 1e-7_c_double, 'analítico loaded velocidade')
        call close_to(modelo_torque(loaded), p%constante_torque * loaded%corrente_a, 0.0_c_double, 'torque equation')
        p%torque_carga = 0.05_c_double
        call modelo_inicializar(external, p, status)
        call modelo_definir_carga(external, 0.2_c_double, status)
        call simulate(external, 0.0_c_double, 1.0_c_double)
        call require(external%omega_rad_s < 0, 'sinalizado externo torque reverses motor')
        call modelo_reiniciar(external, status)
        call close_to(external%tempo_s, 0.0_c_double, 0.0_c_double, 'reiniciar tempo')
        call close_to(external%corrente_a, 0.0_c_double, 0.0_c_double, 'reiniciar corrente')
        call close_to(external%omega_rad_s, 0.0_c_double, 0.0_c_double, 'reiniciar velocidade')
        call close_to(external%parametros%torque_carga, 0.05_c_double, 0.0_c_double, 'reiniciar inicial carga')
        call modelo_definir_carga(external, -0.2_c_double, status)
        call simulate(external, 0.0_c_double, 1.0_c_double)
        call require(external%omega_rad_s > 0 .and. external%corrente_a < 0, 'externally driven regeneration')
        call simulate(full, 100.0_c_double, 60.0_c_double)
        call require(ieee_is_finite(full%omega_rad_s) .and. ieee_is_finite(full%corrente_a), 'long-run stability')
    end subroutine

    subroutine test_invalid()
        type(modelo_motor_t) :: m, before
        type(parametros_motor_t) :: p, invalid
        real(c_double) :: bad(4), valor
        integer(c_int) :: status
        integer :: i, field
        bad = [ieee_value(0.0_c_double, ieee_quiet_nan), ieee_value(0.0_c_double, ieee_positive_inf), &
               ieee_value(0.0_c_double, ieee_negative_inf), -1.0_c_double]
        call modelo_inicializar(m, p, status)
        call modelo_avancar(m, 50.0_c_double, 0.02_c_double, status)
        before = m
        do i = 1, size(bad)
            call modelo_avancar(m, bad(i), 0.02_c_double, status)
            call require(status == MOTOR_ARGUMENTO_INVALIDO, 'inválido duty')
            call modelo_avancar(m, 50.0_c_double, bad(i), status)
            call require(status == MOTOR_ARGUMENTO_INVALIDO, 'inválido interval')
            call modelo_avancar(m, 50.0_c_double, 0.02_c_double, status, bad(i))
            call require(status == MOTOR_ARGUMENTO_INVALIDO, 'inválido internal passo')
            if (i < 4) then
                call modelo_definir_carga(m, bad(i), status)
                call require(status == MOTOR_ARGUMENTO_INVALIDO, 'não-finito carga')
            end if
        end do
        call modelo_avancar(m, 101.0_c_double, 0.02_c_double, status)
        call require(status == MOTOR_ARGUMENTO_INVALIDO, 'duty superior bound')
        call modelo_avancar(m, 50.0_c_double, 0.0_c_double, status)
        call require(status == MOTOR_ARGUMENTO_INVALIDO, 'zero interval')
        call modelo_avancar(m, 50.0_c_double, 1.1_c_double, status)
        call require(status == MOTOR_ARGUMENTO_INVALIDO, 'interval work bound')
        call modelo_avancar(m, 50.0_c_double, 0.02_c_double, status, 0.002_c_double)
        call require(status == MOTOR_ARGUMENTO_INVALIDO, 'máximo internal passo')
        call modelo_avancar(m, 50.0_c_double, 0.02_c_double, status, 1e-9_c_double)
        call require(status == MOTOR_LIMITE_PASSOS, 'subpasso work bound')
        call close_to(m%corrente_a, before%corrente_a, 0.0_c_double, 'inválido inputs preserve corrente')
        call close_to(m%omega_rad_s, before%omega_rad_s, 0.0_c_double, 'inválido inputs preserve velocidade')
        call close_to(m%tempo_s, before%tempo_s, 0.0_c_double, 'inválido inputs preserve tempo')
        do field = 1, 8
            do i = 1, 3
                invalid = p
                valor = bad(i)
                select case (field)
                case (1); invalid%tensao_nominal = valor
                case (2); invalid%resistencia = valor
                case (3); invalid%indutancia = valor
                case (4); invalid%inercia = valor
                case (5); invalid%atrito_viscoso = valor
                case (6); invalid%constante_torque = valor
                case (7); invalid%constante_fcem = valor
                case (8); invalid%torque_carga = valor
                end select
                call modelo_inicializar(m, invalid, status)
                call require(status == MOTOR_ARGUMENTO_INVALIDO, 'não-finito parameter')
            end do
        end do
        invalid = p
        invalid%indutancia = 0
        call require(.not. parametros_validos(invalid), 'zero indutancia')
        invalid%indutancia = 1e-8_c_double
        call modelo_inicializar(m, invalid, status)
        call require(status == MOTOR_OK, 'finito rígido parâmetros pode ser inicializado')
        call modelo_avancar(m, 50.0_c_double, 0.02_c_double, status)
        call require(status == MOTOR_ERRO_NUMERICO, 'rígido passo rejeitado sem saturação')
        call close_to(m%corrente_a, 0.0_c_double, 0.0_c_double, 'rígido rejection transacional')
        invalid = p
        invalid%tensao_nominal = huge(1.0_c_double)
        call modelo_inicializar(m, invalid, status)
        call modelo_avancar(m, 100.0_c_double, 0.02_c_double, status)
        call require(status == MOTOR_ERRO_NUMERICO, 'não-finito stage rejeitado')
        call close_to(m%tempo_s, 0.0_c_double, 0.0_c_double, 'falhou passo preserva tempo')
    end subroutine

    subroutine test_convergence()
        type(modelo_motor_t) :: m(4)
        type(parametros_motor_t) :: p
        real(c_double) :: h(4), errors(3)
        integer(c_int) :: status
        integer :: i
        h = [0.001_c_double, 0.0005_c_double, 0.00025_c_double, 0.00003125_c_double]
        do i = 1, 4
            call modelo_inicializar(m(i), p, status)
            call modelo_avancar(m(i), 50.0_c_double, 0.02_c_double, status, h(i))
            call require(status == MOTOR_OK, 'convergência integration')
        end do
        do i = 1, 3
            errors(i) = sqrt((m(i)%corrente_a - m(4)%corrente_a)**2 + &
                             (m(i)%omega_rad_s - m(4)%omega_rad_s)**2)
        end do
        call require(errors(2) < errors(1) / 8, 'RK4 convergência h/2')
        call require(errors(3) < errors(2) / 8, 'RK4 convergência h/4')
        print '(a,3es14.5)', 'Erros transitórios RK4 (1 ms, 0,5 ms e 0,25 ms): ', errors
    end subroutine

    subroutine decay(estado, contexto, derivada, status)
        real(c_double), intent(in) :: estado(:), contexto(:)
        real(c_double), intent(out) :: derivada(:)
        integer, intent(out) :: status
        derivada = -contexto(1) * estado
        status = 0
    end subroutine

    subroutine test_solver()
        real(c_double) :: resultado(1), bad
        integer :: status
        resultado = 42
        call rk4_integrar(decay, [1.0_c_double], [1.0_c_double], 1.0_c_double, 0.1_c_double, resultado, status)
        call require(status == RK4_OK, 'independent generic solver')
        call close_to(resultado(1), exp(-1.0_c_double), 1e-6_c_double, 'generic exponential solução')
        resultado = 42
        bad = ieee_value(0.0_c_double, ieee_quiet_nan)
        call rk4_integrar(decay, [1.0_c_double], [1.0_c_double], bad, 0.1_c_double, resultado, status)
        call require(status == RK4_INVALID, 'solver rejeita NaN')
        call close_to(resultado(1), 42.0_c_double, 0.0_c_double, 'solver falha leaves resultado inalterado')
    end subroutine
end program
