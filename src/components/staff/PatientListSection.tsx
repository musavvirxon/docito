import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { Avatar, AvatarFallback } from '@/components/ui/avatar';
import { Badge } from '@/components/ui/badge';
import { 
  Users, Search, Phone, Mail, Calendar, UserPlus, 
  RefreshCw, Loader2
} from 'lucide-react';
import { format, parseISO } from 'date-fns';
import { useTranslation } from 'react-i18next';
import { useClinicPatientSearch } from '@/hooks/useClinicPatientSearch';

interface PatientListSectionProps {
  clinicId: string;
  canManagePatients: boolean;
}

export const PatientListSection = ({ 
  clinicId,
  canManagePatients 
}: PatientListSectionProps) => {
  const { t } = useTranslation('dashboard');
  const search = useClinicPatientSearch(clinicId, canManagePatients);
  const filteredPatients = search.patients;
  if (!search.allowed) return <p role="alert">{t('staff.patients.accessDenied')}</p>;

  return (
    <div className="space-y-6">
      <div className="flex items-center justify-between">
        <div>
          <h2 className="text-2xl font-bold text-foreground">{t('staff.patients.title', 'Patients')}</h2>
          <p className="text-muted-foreground">{t('staff.patients.subtitle', 'View and manage patient information')}</p>
        </div>
        <div className="flex gap-2">
          <Button variant="outline" size="sm" onClick={() => void search.refetch()} disabled={search.waiting}>
            <RefreshCw className="w-4 h-4 mr-2" />
            {t('staff.patients.refresh', 'Refresh')}
          </Button>
          {canManagePatients && (
            <Button size="sm">
              <UserPlus className="w-4 h-4 mr-2" />
              {t('staff.patients.addPatient', 'Add Patient')}
            </Button>
          )}
        </div>
      </div>

      <div className="relative max-w-md">
        <Search className="absolute start-3 top-1/2 -translate-y-1/2 w-4 h-4 text-muted-foreground" aria-hidden="true" />
        <Input
          placeholder={t('staff.patients.searchPlaceholder', 'Search patients...')}
          aria-label={t('staff.patients.searchPlaceholder')}
          aria-describedby="patient-search-privacy"
          maxLength={100}
          autoComplete="off"
          value={search.input}
          onChange={(e) => search.setInput(e.target.value)}
          className="ps-10"
        />
      </div>
      <p id="patient-search-privacy" className="text-sm text-muted-foreground">{t('staff.patients.searchPrivacy')}</p>

      <Card>
        <CardHeader>
          <CardTitle className="flex items-center gap-2">
            <Users className="w-5 h-5" />
            {t('staff.patients.directory', 'Patient Directory')} ({filteredPatients.length})
          </CardTitle>
        </CardHeader>
        <CardContent aria-busy={search.waiting}>
          {search.waiting ? (
            <p role="status" className="flex items-center gap-2 py-8 text-muted-foreground"><Loader2 className="h-4 w-4 animate-spin" aria-hidden="true" />{t('staff.patients.searching')}</p>
          ) : search.error ? (
            <div role="alert" className="py-8"><p>{t('staff.patients.searchError')}</p><Button variant="outline" onClick={() => void search.refetch()}>{t('staff.patients.refresh')}</Button></div>
          ) : filteredPatients.length === 0 ? (
            <div className="text-center py-8 text-muted-foreground">
              <Users className="w-12 h-12 mx-auto mb-2 opacity-50" />
              <p>
                {search.input
                  ? t('staff.patients.noMatch', 'No patients match your search') 
                  : t('staff.patients.noPatients', 'No patients found')}
              </p>
            </div>
          ) : (
            <div className="space-y-3">
              {filteredPatients.map((patient) => (
                <div 
                  key={`${patient.source}-${patient.id}`}
                  className="flex items-center justify-between gap-3 p-4 bg-muted/50 rounded-lg"
                >
                  <div className="flex items-center gap-4">
                    <Avatar className="h-12 w-12">
                      <AvatarFallback className="bg-primary/10 text-primary">
                        {patient.full_name?.charAt(0)}
                      </AvatarFallback>
                    </Avatar>
                    <div>
                      <h4 className="font-semibold text-foreground">{patient.full_name}</h4>
                      <div className="flex flex-wrap gap-3 text-sm text-muted-foreground mt-1">
                        {patient.phone && (
                          <span className="flex items-center gap-1">
                            <Phone className="w-3 h-3" />
                            {patient.phone}
                          </span>
                        )}
                        {patient.email && (
                          <span className="flex items-center gap-1">
                            <Mail className="w-3 h-3" />
                            {patient.email}
                          </span>
                        )}
                        {patient.last_visit && (
                          <span className="flex items-center gap-1">
                            <Calendar className="w-3 h-3" />
                            {t('staff.patients.lastVisit', 'Last visit')}: {format(parseISO(patient.last_visit), 'MMM d, yyyy')}
                          </span>
                        )}
                      </div>
                    </div>
                  </div>

                  <div className="flex items-center gap-3">
                    <Badge variant="outline" className="capitalize">
                      {patient.status}
                    </Badge>
                  </div>
                </div>
              ))}
            </div>
          )}
          <div className="flex items-center justify-between mt-4">
            <Button variant="outline" onClick={search.previous} disabled={search.page === 0 || search.waiting}>{t('staff.patients.previous')}</Button>
            <span className="text-sm text-muted-foreground">{t('staff.patients.page', { page: search.page + 1 })}</span>
            <Button variant="outline" onClick={search.next} disabled={!search.hasMore || search.waiting || !!search.error}>{t('staff.patients.next')}</Button>
          </div>
        </CardContent>
      </Card>
    </div>
  );
};
