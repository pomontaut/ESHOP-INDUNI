class HelpMailer < ApplicationMailer
  def ticket(user, summary, details, screen, transcript)
    @user = user
    @summary = summary
    @details = details
    @screen = screen
    @transcript = transcript
    mail(to: HelpAssistant.support_email, reply_to: user.email, subject: "[E-shop Induni — support] #{summary.presence || 'demande d\'aide'}")
  end
end
