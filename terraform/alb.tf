############################
# Existing ALB (managed externally)
############################

data "aws_lb" "main" {
  arn = var.alb_arn
}

############################
# Target Groups
############################

resource "aws_lb_target_group" "web" {
  name        = "${local.name_prefix}-web"
  port        = 5000
  protocol    = "HTTP"
  vpc_id      = var.vpc_id
  target_type = "ip"

  health_check {
    path                = "/"
    healthy_threshold   = 2
    unhealthy_threshold = 5
    timeout             = 10
    interval            = 30
    matcher             = "200"
  }

  tags = merge(local.service_tags["web"], {
    Name = "${local.name_prefix}-web-tg"
  })
}

resource "aws_lb_target_group" "scancodeio" {
  name        = "${local.name_prefix}-scancodeio"
  port        = 8000
  protocol    = "HTTP"
  vpc_id      = var.vpc_id
  target_type = "ip"

  health_check {
    path                = "/"
    healthy_threshold   = 2
    unhealthy_threshold = 5
    timeout             = 10
    interval            = 30
    matcher             = "200,301,302"
  }

  tags = merge(local.service_tags["scancodeio"], {
    Name = "${local.name_prefix}-scancodeio-tg"
  })
}

resource "aws_lb_target_group" "purldb" {
  name        = "${local.name_prefix}-purldb"
  port        = 8000
  protocol    = "HTTP"
  vpc_id      = var.vpc_id
  target_type = "ip"

  health_check {
    path                = "/"
    healthy_threshold   = 2
    unhealthy_threshold = 5
    timeout             = 10
    interval            = 30
    matcher             = "200,301,302"
  }

  tags = merge(local.service_tags["purldb"], {
    Name = "${local.name_prefix}-purldb-tg"
  })
}

############################
# Listener Rules — Host-based routing on existing HTTPS:443
############################

resource "aws_lb_listener_rule" "web" {
  listener_arn = var.alb_https_listener_arn
  priority     = 100

  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.web.arn
  }

  condition {
    host_header {
      values = ["supplyshield.${var.domain_name}"]
    }
  }

  tags = local.service_tags["web"]
}

resource "aws_lb_listener_rule" "scancodeio" {
  listener_arn = var.alb_https_listener_arn
  priority     = 101

  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.scancodeio.arn
  }

  condition {
    host_header {
      values = ["scancodeio.${var.domain_name}"]
    }
  }

  tags = local.service_tags["scancodeio"]
}

resource "aws_lb_listener_rule" "purldb" {
  listener_arn = var.alb_https_listener_arn
  priority     = 102

  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.purldb.arn
  }

  condition {
    host_header {
      values = ["purldb.${var.domain_name}"]
    }
  }

  tags = local.service_tags["purldb"]
}
