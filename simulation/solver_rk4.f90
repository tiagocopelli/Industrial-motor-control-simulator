module integrador_rk4
    use, intrinsic :: iso_c_binding, only: c_double
    use, intrinsic :: ieee_arithmetic, only: ieee_is_finite
    implicit none
    private
    integer, parameter, public :: RK4_OK = 0, RK4_INVALID = 1, RK4_NUMERICAL = 2, RK4_LIMIT = 3
    integer, parameter, public :: RK4_MAX_SUBSTEPS = 100000
    public :: rk4_integrar

    abstract interface
        subroutine ode_rhs(estado, contexto, derivada, status)
            import c_double
            real(c_double), intent(in) :: estado(:), contexto(:)
            real(c_double), intent(out) :: derivada(:)
            integer, intent(out) :: status
        end subroutine
    end interface
contains
    ! RK4 autônomo e independente do hardware. O estado do chamador nunca é modificado.
    ! O resultado só é confirmado depois que todos os subpassos têm sucesso.
    subroutine rk4_integrar(rhs, estado, contexto, intervalo, passo_maximo, resultado, status)
        procedure(ode_rhs) :: rhs
        real(c_double), intent(in) :: estado(:), contexto(:), intervalo, passo_maximo
        real(c_double), intent(inout) :: resultado(:)
        integer, intent(out) :: status
        real(c_double) :: y(size(estado)), stage(size(estado)), next(size(estado))
        real(c_double) :: k1(size(estado)), k2(size(estado)), k3(size(estado)), k4(size(estado))
        real(c_double) :: h, ratio
        integer :: passos, i, code

        status = RK4_INVALID
        if (size(estado) == 0 .or. size(resultado) /= size(estado)) return
        if (.not. all(ieee_is_finite(estado)) .or. .not. all(ieee_is_finite(contexto))) return
        if (.not. ieee_is_finite(intervalo) .or. .not. ieee_is_finite(passo_maximo)) return
        if (intervalo <= 0.0_c_double .or. passo_maximo <= 0.0_c_double) return
        status = RK4_LIMIT
        ! Limitar o trabalho antes de converter para inteiro ou criar um laço excessivo.
        if (intervalo / real(RK4_MAX_SUBSTEPS, c_double) > passo_maximo) return
        ratio = intervalo / passo_maximo
        if (.not. ieee_is_finite(ratio)) return
        if (ratio > real(RK4_MAX_SUBSTEPS, c_double)) return
        passos = max(1, ceiling(ratio))
        h = intervalo / real(passos, c_double)
        y = estado
        status = RK4_NUMERICAL
        do i = 1, passos
            call rhs(y, contexto, k1, code)
            if (code /= 0 .or. .not. all(ieee_is_finite(k1))) return
            stage = y + (h / 2.0_c_double) * k1
            if (.not. all(ieee_is_finite(stage))) return
            call rhs(stage, contexto, k2, code)
            if (code /= 0 .or. .not. all(ieee_is_finite(k2))) return
            stage = y + (h / 2.0_c_double) * k2
            if (.not. all(ieee_is_finite(stage))) return
            call rhs(stage, contexto, k3, code)
            if (code /= 0 .or. .not. all(ieee_is_finite(k3))) return
            stage = y + h * k3
            if (.not. all(ieee_is_finite(stage))) return
            call rhs(stage, contexto, k4, code)
            if (code /= 0 .or. .not. all(ieee_is_finite(k4))) return
            ! Escalonar cada estágio antes de somar, evitando somas desnecessariamente grandes.
            next = y + (h / 6.0_c_double) * k1 + (h / 3.0_c_double) * k2 &
                     + (h / 3.0_c_double) * k3 + (h / 6.0_c_double) * k4
            if (.not. all(ieee_is_finite(next))) return
            y = next
        end do
        resultado = y
        status = RK4_OK
    end subroutine
end module
